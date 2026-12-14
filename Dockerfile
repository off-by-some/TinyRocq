# syntax=docker/dockerfile:1
#
# TinyRocq multi-stage build.
#
#   base            Upstream Coq 8.20.1 install, untouched. Source for "core".
#   builder         base + the full SDK library set, one opam invocation.
#                   Source for "sdk"; tagged tinyrocq:builder as a dev image.
#   packaged-core   base's opam switch, trimmed into /opt/tinyrocq.
#   packaged-sdk    builder's opam switch, trimmed into /opt/tinyrocq.
#   export-core     /opt/tinyrocq only, for `docker buildx --output type=local`.
#   export-sdk      Same, for the sdk tree.
#   busybox         COPY --from source for the scratch variants.
#   core / sdk               FROM scratch, + packaged-{core,sdk}.
#   core-debian / sdk-debian FROM debian:bookworm-slim, + packaged-{core,sdk}.
#
# packaged-core and packaged-sdk are the only stages that run the packaging
# script; every runtime image below only COPYs its result. The portable
# tar.zst archives (`build --portable`) are produced from the same two
# stages, so the images and the archives are always built from identical
# trees.

ARG COQ_VERSION=8.20.1
# coqorg/coq:8.20.1, resolved 2026-12-13.
ARG COQ_BASE_DIGEST=sha256:3675f124508d7bbfcd509000d5d67e76ed66c1945ccb1f455ce57c6e5d6d52a1
# debian:bookworm-slim, resolved 2026-12-13.
ARG DEBIAN_DIGEST=sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e
# busybox:musl, resolved 2026-12-13. Statically linked; see the busybox
# stage below for why that matters.
ARG BUSYBOX_DIGEST=sha256:80e38f9a1b39188b8bdb28879178edb322a4402b081a9aedda1924609decd6f6

ARG BUILD_JOBS=0

# base: upstream Coq install, unmodified. The "core" profile ships exactly
# this - nothing is added or compiled on top of it.
FROM coqorg/coq:${COQ_VERSION}@${COQ_BASE_DIGEST} AS base

USER coq
ENV OPAMROOT=/home/coq/.opam

RUN opam exec -- coqc --version

# builder: base + the extended SDK library set, installed in a single
# opam invocation. Tagged tinyrocq:builder for interactive/development
# use; not a release image.
FROM base AS builder

ARG COQ_VERSION
ARG BUILD_JOBS

# BUILD_JOBS=0 selects nproc at build time.
RUN jobs="${BUILD_JOBS}"; \
    if [ "$jobs" = "0" ]; then jobs="$(nproc)"; fi; \
    printf 'tinyrocq: building with %s parallel jobs\n' "$jobs"; \
    opam update --yes && \
    opam install --yes --jobs="$jobs" \
        coq.${COQ_VERSION} \
        coq-aac-tactics \
        coq-coquelicot \
        coq-equations \
        coq-ext-lib \
        coq-flocq \
        coq-hammer-tactics \
        coq-interval \
        coq-itauto \
        coq-mathcomp-algebra-tactics \
        coq-mathcomp-analysis \
        coq-mathcomp-finmap \
        coq-mathcomp-multinomials \
        coq-mathcomp-word \
        coq-mathcomp-zify \
        coq-quickchick \
        coq-stdpp \
    && opam clean --all --switch-cleanup --logs

# coq-relation-algebra is excluded: it fails to compile against this
# library set.

RUN opam exec -- coqc --version

# packaged-core / packaged-sdk: trimmed, relocatable /opt/tinyrocq trees.
# Both run the same packaging script with the same exclusion/strip/audit
# logic; the content difference comes entirely from which stage's opam
# switch each one packages.
FROM base AS packaged-core

ARG COQ_VERSION
ARG BUILD_JOBS
# /opt is owned by root. This stage is not shipped, so running as root
# here has no effect on the runtime images, which all switch to a
# non-root user.
USER root
COPY scripts/package-stage.sh scripts/portable-launcher.sh /tmp/
RUN BUILD_JOBS="${BUILD_JOBS}" bash /tmp/package-stage.sh core "${COQ_VERSION}" /tmp/portable-launcher.sh \
    && rm -f /tmp/package-stage.sh /tmp/portable-launcher.sh
COPY LICENSE NOTICE /opt/tinyrocq/

FROM builder AS packaged-sdk

ARG COQ_VERSION
ARG BUILD_JOBS
USER root
COPY scripts/package-stage.sh scripts/portable-launcher.sh /tmp/
RUN BUILD_JOBS="${BUILD_JOBS}" bash /tmp/package-stage.sh sdk "${COQ_VERSION}" /tmp/portable-launcher.sh \
    && rm -f /tmp/package-stage.sh /tmp/portable-launcher.sh
COPY LICENSE NOTICE /opt/tinyrocq/

# export-core / export-sdk: contain nothing but /opt/tinyrocq. buildx's
# local output exporter (`--output type=local,dest=...`) dumps a stage's
# entire filesystem, and packaged-core/packaged-sdk still carry the full,
# untrimmed opam switch alongside /opt/tinyrocq; these two stages give
# `build --portable` a filesystem that is exactly the trimmed tree.
FROM scratch AS export-core
COPY --from=packaged-core /opt/tinyrocq /opt/tinyrocq

FROM scratch AS export-sdk
COPY --from=packaged-sdk /opt/tinyrocq /opt/tinyrocq

# busybox: a COPY --from source only; this stage is never run directly.
# Statically linked against musl, with no dynamic loader or libc
# dependency of its own, so it can be exec'd in a scratch stage before
# anything else exists there.
FROM busybox:musl@${BUSYBOX_DIGEST} AS busybox

# core / sdk: scratch runtime images. Contents are limited to the dynamic
# loader, the shared libraries the packaged binaries require (libc, libm,
# libgmp), BusyBox for /bin/sh and coreutils, and the packaged proof
# environment. No opam, no package manager, no C toolchain, so
# QuickChick's extraction-and-run feature is unavailable here; see
# sdk-debian for that.
FROM scratch AS core

ARG COQ_VERSION

# --install creates a symlink for every BusyBox applet (sh, coreutils)
# in /bin; both RUN steps exec BusyBox directly, since no shell exists
# yet for a shell-form RUN to use.
COPY --from=busybox /bin/busybox /bin/busybox
RUN ["/bin/busybox", "--install", "-s", "/bin"]
RUN ["/bin/mkdir", "-m", "1777", "/tmp"]

# libc, libm, and the dynamic loader, taken from the same image the
# packaged binaries were built in, so their versions match exactly.
COPY --from=base \
    /lib/x86_64-linux-gnu/libc.so.6 \
    /lib/x86_64-linux-gnu/libm.so.6 \
    /lib/x86_64-linux-gnu/
COPY --from=base /lib64/ld-linux-x86-64.so.2 /lib64/ld-linux-x86-64.so.2

COPY --from=packaged-core /opt/tinyrocq /opt/tinyrocq

LABEL org.opencontainers.image.title="TinyRocq core"
LABEL org.opencontainers.image.description="Minimal Coq 8.20 proof environment (scratch)"
LABEL org.opencontainers.image.version="${COQ_VERSION}-core"

ENV PATH="/opt/tinyrocq:/opt/tinyrocq/bin:/bin" \
    HOME=/tmp

USER 65532:65532
WORKDIR /workspace

ENTRYPOINT ["/opt/tinyrocq/coq"]

FROM scratch AS sdk

ARG COQ_VERSION

COPY --from=busybox /bin/busybox /bin/busybox
RUN ["/bin/busybox", "--install", "-s", "/bin"]
RUN ["/bin/mkdir", "-m", "1777", "/tmp"]

COPY --from=base \
    /lib/x86_64-linux-gnu/libc.so.6 \
    /lib/x86_64-linux-gnu/libm.so.6 \
    /lib/x86_64-linux-gnu/
COPY --from=base /lib64/ld-linux-x86-64.so.2 /lib64/ld-linux-x86-64.so.2

COPY --from=packaged-sdk /opt/tinyrocq /opt/tinyrocq

LABEL org.opencontainers.image.title="TinyRocq sdk"
LABEL org.opencontainers.image.description="Batteries-included Coq 8.20 proof development SDK (scratch)"
LABEL org.opencontainers.image.version="${COQ_VERSION}-sdk"

ENV PATH="/opt/tinyrocq:/opt/tinyrocq/bin:/bin" \
    HOME=/tmp

USER 65532:65532
WORKDIR /workspace

ENTRYPOINT ["/opt/tinyrocq/coq"]

# core-debian / sdk-debian: Debian userspace runtime images, built on
# debian:bookworm-slim instead of scratch. sdk-debian additionally
# installs a C toolchain, required for QuickChick's extraction-and-run
# feature.
FROM debian:bookworm-slim@${DEBIAN_DIGEST} AS core-debian

ARG COQ_VERSION

RUN groupadd --system tinyrocq \
    && useradd --system --gid tinyrocq --create-home --home-dir /workspace \
        --shell /usr/sbin/nologin tinyrocq

COPY --from=packaged-core /opt/tinyrocq /opt/tinyrocq

LABEL org.opencontainers.image.title="TinyRocq core (Debian)"
LABEL org.opencontainers.image.description="Minimal Coq 8.20 proof environment (debian:bookworm-slim)"
LABEL org.opencontainers.image.version="${COQ_VERSION}-core-debian"

ENV PATH="/opt/tinyrocq:/opt/tinyrocq/bin:${PATH}" \
    HOME=/workspace

USER tinyrocq:tinyrocq
WORKDIR /workspace

ENTRYPOINT ["/opt/tinyrocq/coq"]

FROM debian:bookworm-slim@${DEBIAN_DIGEST} AS sdk-debian

ARG COQ_VERSION

RUN apt-get update \
    && apt-get install --yes --no-install-recommends gcc libc6-dev binutils \
    && rm -rf /var/lib/apt/lists/*

RUN groupadd --system tinyrocq \
    && useradd --system --gid tinyrocq --create-home --home-dir /workspace \
        --shell /usr/sbin/nologin tinyrocq

COPY --from=packaged-sdk /opt/tinyrocq /opt/tinyrocq

LABEL org.opencontainers.image.title="TinyRocq sdk (Debian)"
LABEL org.opencontainers.image.description="Batteries-included Coq 8.20 proof development SDK, with a C toolchain for QuickChick (debian:bookworm-slim)"
LABEL org.opencontainers.image.version="${COQ_VERSION}-sdk-debian"

ENV PATH="/opt/tinyrocq:/opt/tinyrocq/bin:${PATH}" \
    HOME=/workspace

USER tinyrocq:tinyrocq
WORKDIR /workspace

ENTRYPOINT ["/opt/tinyrocq/coq"]
