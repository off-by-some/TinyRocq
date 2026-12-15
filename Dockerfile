# syntax=docker/dockerfile:1
#
# tinyrocq multi-stage build.
#
#   base              Upstream Coq switch; source for core.
#   builder           Extended SDK switch; also used as a development image.
#   packaged-core     Trimmed core distribution in /opt/tinyrocq.
#   packaged-sdk      Trimmed SDK distribution in /opt/tinyrocq.
#   export-core       Portable core filesystem for the Buildx local exporter.
#   export-sdk        Portable SDK filesystem for the Buildx local exporter.
#   busybox           Static BusyBox binary for scratch runtimes.
#   runtime-scratch   Shared minimal userspace (Linux x86-64).
#   runtime-debian    Shared Debian userspace.
#   core / sdk        Scratch runtime images.
#   core-debian / sdk-debian  Debian runtime images.
#
# Each profile has a single packaging stage. Docker images and portable
# archives consume its output; runtime and export stages do not perform
# any additional proof-environment packaging.

ARG COQ_VERSION=8.20.1
# coqorg/coq:8.20.1, resolved 2026-12-13.
ARG COQ_BASE_DIGEST=sha256:3675f124508d7bbfcd509000d5d67e76ed66c1945ccb1f455ce57c6e5d6d52a1
# debian:bookworm-slim, resolved 2026-12-13.
ARG DEBIAN_DIGEST=sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e
# busybox:musl, resolved 2026-12-13. Statically linked; see the busybox
# stage below for why that matters.
ARG BUSYBOX_DIGEST=sha256:80e38f9a1b39188b8bdb28879178edb322a4402b081a9aedda1924609decd6f6

ARG BUILD_JOBS=0

# base: upstream Coq switch, without additional libraries or compilation.
# The core distribution is produced by trimming this switch.
FROM coqorg/coq:${COQ_VERSION}@${COQ_BASE_DIGEST} AS base

USER coq
ENV OPAMROOT=/home/coq/.opam

RUN opam exec -- coqc --version

# builder: extends the upstream switch with the SDK library set.
# Tagged tinyrocq:builder for development use; not a release image.
FROM base AS builder

ENV OPAMERRLOGLEN=0

# Bump this value to refresh the cached opam repository snapshot.
ARG OPAM_UPDATE_EPOCH=0
RUN printf 'tinyrocq: opam repository refresh %s\n' "${OPAM_UPDATE_EPOCH}" \
    && opam update --yes

ARG COQ_VERSION
# BUILD_JOBS=0 selects nproc; BUILD_PACKAGE_JOBS limits concurrent
# package builds. Divide the CPU budget between their build recipes.
ARG BUILD_JOBS
ARG BUILD_PACKAGE_JOBS=3

# Keep exact version requests across installation layers, so a later
# solver invocation cannot silently replace an explicitly selected version.
COPY --chown=1000:1000 --chmod=755 <<'EOF' /tmp/tinyrocq-sdk-install
#!/bin/bash
set -euo pipefail

mode="$1"
shift

budget="${BUILD_JOBS:-0}"
if [[ "$budget" == 0 ]]; then budget="$(nproc)"; fi
slots="${BUILD_PACKAGE_JOBS:-3}"

if ! [[ "$budget" =~ ^[1-9][0-9]*$ && "$slots" =~ ^[1-9][0-9]*$ ]]; then
    echo 'tinyrocq: build job counts must be positive integers (BUILD_JOBS=0 is automatic)' >&2
    exit 1
fi

case "$mode" in
    balanced)
        if (( slots > budget )); then slots="$budget"; fi
        ;;
    full) slots=1 ;;
    *) echo "tinyrocq: invalid build mode: $mode" >&2; exit 1 ;;
esac
workers=$(( budget / slots ))

# Preserve explicitly requested versions from earlier layers.
requests=/tmp/tinyrocq-sdk-packages
previous=()
if [[ -f "$requests" ]]; then mapfile -t previous < "$requests"; fi

printf 'tinyrocq: %s concurrent package builds, %s jobs per package\n' \
    "$slots" "$workers"
OPAMVAR_jobs="$workers" \
    opam install --yes --jobs="$slots" "${previous[@]}" "$@"

# Verify the resolved switch, not just the requested package list.
installed="$(opam list --installed --short --columns=package --color=never)"
for package in "${previous[@]}" "$@"; do
    if ! grep -Fxq -- "$package" <<< "$installed"; then
        echo "tinyrocq: expected installed package missing: $package" >&2
        exit 1
    fi
done
printf '%s\n' "$@" >> "$requests"

# Preserve the BuildKit-mounted source cache for future installations.
opam clean --switch-cleanup --logs
EOF

# MathComp 2.4.0 matches the version InfoTheo's upstream CI targets for
# Coq 8.20 (see coq-infotheo's own .github/workflows/docker-action.yml).
#
# Hierarchy Builder is pinned here, in the same layer as these other
# foundations, before Analysis and InfoTheo are requested in later
# layers. Each later layer's solve covers every package requested so
# far plus whatever it adds, and the solver is only forced to keep an
# already-installed package's version when that exact version is
# itself part of the request; left unpinned, the InfoTheo layer could
# drift Hierarchy Builder onto its newer >= 1.10.0 branch (which also
# requires elpi >= 3.0.0) and recompile everything built on top of it.
#
# Pin finmap to a compatible version and install the mathematical
# foundations before the more expensive Analysis library.
RUN --mount=type=cache,id=tinyrocq-opam-downloads,target=/home/coq/.opam/download-cache,uid=1000,gid=1000,sharing=locked \
    /tmp/tinyrocq-sdk-install balanced \
        coq.${COQ_VERSION} \
        coq-coquelicot.3.4.5 \
        coq-flocq.4.2.2 \
        coq-hierarchy-builder.1.9.1 \
        coq-interval.4.11.5 \
        coq-mathcomp-algebra-tactics.1.2.7 \
        coq-mathcomp-finmap.2.2.2 \
        coq-mathcomp-ssreflect.2.4.0 \
        coq-mathcomp-zify.1.6.0+2.3+8.18

# Analysis is a particularly expensive build. Cache it independently
# and allow its build recipe to use the full CPU budget.
#
# Held at 1.14.0, not the newer 1.15.0: InfoTheo's
# source_coding_vl_converse.v rewrites using Analysis' intrD1 lemma,
# which moved from classical/unstable.v to classical/mathcomp_extra.v
# between these two releases and had its equality direction reversed
# (i%:~R + 1 = (i + 1)%:~R in 1.14.0, vs. (i + 1)%:~R = i%:~R + 1 in
# 1.15.0) - confirmed directly against both releases' sources, not
# just inferred from the failure log. Reals Stdlib is InfoTheo's own
# transitive dependency, held at the matching 1.14.0 release line.
RUN --mount=type=cache,id=tinyrocq-opam-downloads,target=/home/coq/.opam/download-cache,uid=1000,gid=1000,sharing=locked \
    /tmp/tinyrocq-sdk-install full \
        coq-mathcomp-analysis.1.14.0 \
        coq-mathcomp-reals-stdlib.1.14.0

# Remaining SDK libraries and tactics, built with balanced parallelism.
RUN --mount=type=cache,id=tinyrocq-opam-downloads,target=/home/coq/.opam/download-cache,uid=1000,gid=1000,sharing=locked \
    /tmp/tinyrocq-sdk-install balanced \
        coq-aac-tactics.8.20.0 \
        coq-equations.1.3.1+8.20 \
        coq-ext-lib.0.13.2 \
        coq-hammer-tactics.1.3.2+8.20 \
        coq-itauto.8.20.0 \
        coq-mathcomp-multinomials.2.4.0 \
        coq-mathcomp-word.3.5 \
        coq-quickchick.2.2.0 \
        coq-stdpp.1.12.0

# InfoTheo in its own layer so the rest of the SDK build cache survives
# untouched if its own dependencies ever need to move again.
RUN --mount=type=cache,id=tinyrocq-opam-downloads,target=/home/coq/.opam/download-cache,uid=1000,gid=1000,sharing=locked \
    /tmp/tinyrocq-sdk-install full \
        coq-infotheo.0.9.6

# Build Relation Algebra separately to disable its optional SSReflect
# and AAC tactics integrations as a workaround for compilation failures
# with the SDK dependency set.
#
# Opam derives %{pkg:enable}% from %{pkg:installed}%. Overriding the
# latter via OPAMVAR forces the corresponding configure flags to
# --disable-ssr and --disable-aac without modifying the installed
# package state or patching the upstream build recipe.
#
# SSReflect and AAC tactics remain independently available in the SDK.
RUN --mount=type=cache,id=tinyrocq-opam-downloads,target=/home/coq/.opam/download-cache,uid=1000,gid=1000,sharing=locked \
    OPAMVAR_coq_mathcomp_ssreflect_installed=false \
    OPAMVAR_coq_aac_tactics_installed=false \
        /tmp/tinyrocq-sdk-install full \
            coq-relation-algebra.1.7.11

RUN rm -f /tmp/tinyrocq-sdk-install /tmp/tinyrocq-sdk-packages \
    && opam exec -- coqc --version

# packaged-core / packaged-sdk: minimal, relocatable /opt/tinyrocq trees.
# Both stages share the same packaging, stripping, exclusion, and audit
# logic. Their contents differ solely in the source opam switch,
# ensuring consistent packaging across both profiles.
FROM base AS packaged-core

ARG COQ_VERSION
ARG BUILD_JOBS

# /opt is owned by root. This stage is not shipped, so running as root
# here has no effect on the runtime images, which all switch to a
# non-root user.
USER root
COPY scripts/package-stage.sh scripts/portable-launcher.sh scripts/generate-package-table.sh /tmp/
RUN BUILD_JOBS="${BUILD_JOBS}" bash /tmp/package-stage.sh \
        core "${COQ_VERSION}" \
        /tmp/portable-launcher.sh /tmp/generate-package-table.sh \
    && rm -f /tmp/package-stage.sh /tmp/portable-launcher.sh \
        /tmp/generate-package-table.sh
COPY LICENSE NOTICE /opt/tinyrocq/

FROM builder AS packaged-sdk

ARG COQ_VERSION
ARG BUILD_JOBS
USER root
COPY scripts/package-stage.sh scripts/portable-launcher.sh scripts/generate-package-table.sh /tmp/
RUN BUILD_JOBS="${BUILD_JOBS}" bash /tmp/package-stage.sh \
        sdk "${COQ_VERSION}" \
        /tmp/portable-launcher.sh /tmp/generate-package-table.sh \
    && rm -f /tmp/package-stage.sh /tmp/portable-launcher.sh \
        /tmp/generate-package-table.sh
COPY LICENSE NOTICE /opt/tinyrocq/

# export-core / export-sdk: contain only the packaged /opt/tinyrocq trees.
# Buildx's local exporter (--output type=local) exports the entire stage
# filesystem, so these stages isolate the trimmed distributions from
# the full opam switches retained by packaged-core and packaged-sdk.
# This ensures `build --portable` exports only the intended contents.
FROM scratch AS export-core
COPY --from=packaged-core /opt/tinyrocq /opt/tinyrocq

FROM scratch AS export-sdk
COPY --from=packaged-sdk /opt/tinyrocq /opt/tinyrocq

# busybox: a COPY --from source only. The static musl binary can run in
# scratch without a dynamic loader or shared libraries of its own.
FROM busybox:musl@${BUSYBOX_DIGEST} AS busybox

# runtime-scratch: shared minimal userspace for both profiles.
# No opam, package manager, or C toolchain; QuickChick's native
# extraction-and-run feature requires the sdk-debian image instead.
FROM scratch AS runtime-scratch

# Bootstrap BusyBox applets without relying on an existing shell.
# /tmp is world-writable; /workspace belongs to the runtime user.
COPY --from=busybox /bin/busybox /bin/busybox
RUN ["/bin/busybox", "--install", "-s", "/bin"]
RUN ["/bin/mkdir", "-m", "1777", "/tmp"]
RUN ["/bin/mkdir", "-p", "/workspace"]
RUN ["/bin/chown", "65532:65532", "/workspace"]

# Match the glibc and dynamic loader used by the build environment.
COPY --from=base \
    /lib/x86_64-linux-gnu/libc.so.6 \
    /lib/x86_64-linux-gnu/libm.so.6 \
    /lib/x86_64-linux-gnu/
COPY --from=base /lib64/ld-linux-x86-64.so.2 /lib64/ld-linux-x86-64.so.2

ENV PATH="/opt/tinyrocq:/opt/tinyrocq/bin:/bin" \
    HOME=/tmp

USER 65532:65532
WORKDIR /workspace
ENTRYPOINT ["/opt/tinyrocq/coq"]

# core / sdk: the same runtime, with different packaged proof environments.
FROM runtime-scratch AS core

ARG COQ_VERSION

COPY --from=packaged-core /opt/tinyrocq /opt/tinyrocq

LABEL org.opencontainers.image.title="tinyrocq core" \
      org.opencontainers.image.description="Minimal Coq ${COQ_VERSION} proof environment (scratch)" \
      org.opencontainers.image.version="${COQ_VERSION}-core"

FROM runtime-scratch AS sdk

ARG COQ_VERSION

COPY --from=packaged-sdk /opt/tinyrocq /opt/tinyrocq

LABEL org.opencontainers.image.title="tinyrocq sdk" \
      org.opencontainers.image.description="Batteries-included Coq ${COQ_VERSION} proof development SDK (scratch)" \
      org.opencontainers.image.version="${COQ_VERSION}-sdk"

# runtime-debian: shared userspace and runtime account. The stage remains
# root so derived images can install system packages; both release targets
# explicitly switch to the unprivileged runtime user.
FROM debian:bookworm-slim@${DEBIAN_DIGEST} AS runtime-debian

RUN groupadd --system tinyrocq \
    && useradd --system --gid tinyrocq --create-home --home-dir /workspace \
        --shell /usr/sbin/nologin tinyrocq

ENV PATH="/opt/tinyrocq:/opt/tinyrocq/bin:${PATH}" \
    HOME=/workspace

WORKDIR /workspace
ENTRYPOINT ["/opt/tinyrocq/coq"]

FROM runtime-debian AS core-debian

ARG COQ_VERSION

COPY --from=packaged-core /opt/tinyrocq /opt/tinyrocq

LABEL org.opencontainers.image.title="tinyrocq core (Debian)" \
      org.opencontainers.image.description="Minimal Coq ${COQ_VERSION} proof environment (debian:bookworm-slim)" \
      org.opencontainers.image.version="${COQ_VERSION}-core-debian"

USER tinyrocq:tinyrocq

# sdk-debian: adds the C toolchain needed by QuickChick's native
# extraction-and-run feature.
FROM runtime-debian AS sdk-debian

ARG COQ_VERSION

# APT::Sandbox::User=root works around a container-specific issue, not
# a real trust problem: apt normally runs its gpgv verification step as
# the unprivileged _apt user, which in some container filesystem setups
# can't actually access the files it just downloaded to verify them -
# apt reports that as "At least one invalid signature was encountered"
# rather than a permissions error. 
RUN export HOME=/root; cd / \
    && apt-get -o APT::Sandbox::User=root update \
    && apt-get -o APT::Sandbox::User=root install --yes --no-install-recommends gcc libc6-dev binutils \
    && rm -rf /var/lib/apt/lists/*

COPY --from=packaged-sdk /opt/tinyrocq /opt/tinyrocq

LABEL org.opencontainers.image.title="tinyrocq sdk (Debian)" \
      org.opencontainers.image.description="Batteries-included Coq ${COQ_VERSION} proof development SDK, with a C toolchain for QuickChick (debian:bookworm-slim)" \
      org.opencontainers.image.version="${COQ_VERSION}-sdk-debian"

USER tinyrocq:tinyrocq
