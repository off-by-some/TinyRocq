#!/usr/bin/env bash
#
# Packages the opam switch available in the current build stage into
# /opt/tinyrocq: a trimmed, relocatable proof environment. Runs as a
# Dockerfile RUN step (COPYed in, then deleted) - never on the host. The
# resulting /opt/tinyrocq tree is reused unmodified by every consumer:
# the scratch and Debian runtime images (COPY --from=this-stage), and the
# portable tar.zst archives (tar'd up by the host-side build script after
# `docker buildx build --output type=local` extracts this stage).
#
# Usage: package-stage.sh <profile> <coq_version> <launcher_template>
#   profile           "core" or "sdk" - used only for labeling, not logic;
#                      the actual content difference comes entirely from
#                      which opam switch this script happens to run against.
#   coq_version        e.g. "8.20.1"
#   launcher_template  path to portable-launcher.sh (COPYed in alongside
#                      this script)
#
# $BUILD_JOBS (env, default "0" meaning nproc) controls strip parallelism,
# matching the --jobs/-j option `build` exposes and threads through to the
# opam install step too.

set -Eeuo pipefail

readonly profile="$1"
readonly coq_version="$2"
readonly launcher_src="$3"

jobs="${BUILD_JOBS:-0}"
if [[ "$jobs" == "0" ]]; then
    jobs="$(nproc)"
fi
readonly jobs

readonly stage=/opt/tinyrocq
readonly prefix="$(opam exec -- opam var prefix)"

rm -rf "$stage"
mkdir -p "$stage"

printf 'tinyrocq: staging %s profile from %s ...\n' "$profile" "$prefix" >&2
rsync -a \
    --exclude='.opam-switch' \
    --exclude='*.cmt' \
    --exclude='*.cmti' \
    --exclude='*.glob' \
    --exclude='/bin/*.byte' \
    --exclude='/bin/dune' \
    --exclude='/bin/ocamldebug' \
    --exclude='/bin/ocaml' \
    --exclude='/bin/sertop' \
    --exclude='/bin/sertok' \
    --exclude='/bin/sername' \
    --exclude='/bin/sercomp' \
    --exclude='/bin/coqidetop.opt' \
    --exclude='/bin/coqidetop.byte' \
    --exclude='/lib/coq-serapi' \
    --exclude='/lib/coqide-server' \
    --exclude='/lib/ppx_import/ppx.exe' \
    --exclude='/lib/ppxlib/metaquot/ppx.exe' \
    --exclude='/lib/elpi/trace/ppx/ppx.exe' \
    --exclude='/lib/ppx_deriving/ppx_deriving' \
    --exclude='/lib/ocaml/compiler-libs' \
    --exclude='/lib/ocaml/ocamldoc' \
    --exclude='/lib/ocaml/expunge' \
    --exclude='/bin/ocamlcmt' \
    --exclude='/bin/ocamldoc' \
    --exclude='/bin/ocamldoc.opt' \
    --exclude='/bin/ocamlobjinfo.opt' \
    --exclude='/bin/ocamlobjinfo' \
    "$prefix"/ "$stage"/

# Coq's own plugins (vernac, kernel, tactics, ltac, ssreflect, ...) load at
# runtime via their .cmxs - the matching .a/.cma are only for statically
# linking a *new* OCaml program against Coq as a library, which nothing
# here does (QuickChick's own native-link step only needs zarith and
# unix, both untouched below).
find "$stage/lib/coq-core" \( -name '*.a' -o -name '*.cma' \) -delete 2>/dev/null || true

# Identify ELF executables/shared objects by magic number (no `file`
# dependency) rather than by extension, so this also correctly catches
# .cmxs (real ELF shared objects) while leaving OCaml's own non-ELF
# artifacts (.cmx/.cmi/.cma) and ar-format .a static archives untouched -
# strip can rewrite archive members without fixing up the archive index,
# which would quietly break them for linking.
readonly elf_list="$(mktemp)"
while IFS= read -r -d '' f; do
    magic=''
    IFS= read -r -n 4 magic < "$f" 2>/dev/null || true
    if [[ "$magic" == $'\x7fELF' ]]; then
        printf '%s\0' "$f" >> "$elf_list"
    fi
done < <(find "$stage" -type f -print0)

printf 'tinyrocq: stripping debug symbols from %d ELF files ...\n' \
    "$(tr -cd '\0' < "$elf_list" | wc -c)" >&2
if [[ -s "$elf_list" ]]; then
    xargs -0 -a "$elf_list" -P "$jobs" -n 64 strip --strip-unneeded
fi

printf 'tinyrocq: templating findlib/ld search paths ...\n' >&2
readonly placeholder='__COQ_PORTABLE_ROOT__'
sed "s#${prefix}#${placeholder}#g" "$stage/lib/findlib.conf" > "$stage/lib/findlib.conf.in"
rm "$stage/lib/findlib.conf"
sed "s#${prefix}#${placeholder}#g" "$stage/lib/ocaml/ld.conf" > "$stage/lib/ocaml/ld.conf.in"
rm "$stage/lib/ocaml/ld.conf"

printf 'tinyrocq: auditing relocatability ...\n' >&2
# Any symlink still pointing into the build-time opam root would dangle
# wherever this tree ends up (/opt/tinyrocq, an extracted tarball, ...).
bad_links="$(find "$stage" -type l -lname "${prefix}/*" 2>/dev/null || true)"
if [[ -n "$bad_links" ]]; then
    printf 'tinyrocq: error: absolute symlinks still point into the build prefix:\n%s\n' \
        "$bad_links" >&2
    exit 1
fi
# Dangling symlinks are most likely fallout from one of the --exclude
# rules above removing something another path still links to.
dangling="$(find "$stage" -xtype l 2>/dev/null || true)"
if [[ -n "$dangling" ]]; then
    printf 'tinyrocq: warning: dangling symlinks in the bundle:\n%s\n' "$dangling" >&2
fi
# An embedded RPATH/RUNPATH pointing into the build prefix would break at
# the same place the findlib/ld.conf templating above fixes; this bundle
# has never had any (nothing here needs it), so treat finding one as a
# packaging regression to investigate, not assume is safe to relocate.
bad_rpaths="$(xargs -0 -a "$elf_list" readelf -d 2>/dev/null \
    | grep -E 'RPATH|RUNPATH' | grep -F "$prefix" || true)"
if [[ -n "$bad_rpaths" ]]; then
    printf 'tinyrocq: error: found RPATH/RUNPATH entries pointing into the build prefix:\n%s\n' \
        "$bad_rpaths" >&2
    exit 1
fi
# Residual text references to the build prefix (outside the .in templates
# above, which intentionally hold one until the launcher resolves it) -
# grep -I skips the now-stripped binaries, so this only catches config or
# script files that would need the same placeholder treatment.
leftover="$(grep -rIlF -- "$prefix" "$stage" 2>/dev/null || true)"
if [[ -n "$leftover" ]]; then
    printf 'tinyrocq: warning: files still reference the build prefix as text (not necessarily broken - check each):\n%s\n' \
        "$leftover" >&2
fi

printf 'tinyrocq: checking the bundle'"'"'s minimum glibc/libstdc++ versions ...\n' >&2
version_report="$(xargs -0 -a "$elf_list" readelf -V 2>/dev/null \
    | grep -oE '(GLIBC|GLIBCXX|CXXABI)_[0-9]+(\.[0-9]+)*' \
    | sort -t_ -k2 -V -u || true)"
readonly min_glibc="$(grep '^GLIBC_' <<<"$version_report" | sort -t_ -k2 -V | tail -1)"
if [[ -n "$version_report" ]]; then
    printf 'tinyrocq: versioned symbols required: %s\n' "$(tr '\n' ' ' <<<"$version_report")" >&2
fi

printf 'tinyrocq: determining this bundle'"'"'s own external shared-library closure ...\n' >&2
# Everything this bundle's binaries link against that lives *outside* the
# opam prefix - i.e. what a from-scratch Docker image needs to provide
# itself, since scratch has nothing at all. Portable (non-Docker) use
# relies on the target already having a compatible glibc for the first
# two; libgmp is bundled below either way since it's far less universally
# preinstalled than libc/libm.
external_libs="$(xargs -0 -a "$elf_list" ldd 2>/dev/null \
    | grep -oE '/[^ ]+\.so[0-9.]*' \
    | sort -u || true)"
rm -f "$elf_list"
# Written outside $stage so it never ships inside /opt/tinyrocq itself -
# this is bookkeeping for the Dockerfile's scratch-assembly stage, which
# reads it via `COPY --from=<this stage> /tmp/tinyrocq-external-libs.txt`.
printf '%s\n' "$external_libs" > /tmp/tinyrocq-external-libs.txt
if [[ -n "$external_libs" ]]; then
    printf 'tinyrocq: external shared libraries required:\n%s\n' "$external_libs" >&2
fi

printf 'tinyrocq: bundling runtime libraries ...\n' >&2
mkdir -p "$stage/runtime/lib"
for lib in libgmp.so.10; do
    found="$(find /usr/lib /lib -name "$lib" -print -quit 2>/dev/null)"
    if [[ -z "$found" ]]; then
        printf 'tinyrocq: warning: %s not found in the image, skipping\n' "$lib" >&2
        continue
    fi
    real="$(readlink -f "$found")"
    cp "$real" "$stage/runtime/lib/$(basename "$real")"
    ln -s "$(basename "$real")" "$stage/runtime/lib/$lib"
    # Unversioned dev-style symlink: QuickChick's native-link step passes
    # plain -lgmp, which ld only resolves via the unversioned name.
    ln -s "$lib" "$stage/runtime/lib/${lib%.so.*}.so"
done

printf 'tinyrocq: bundling runtime tools ...\n' >&2
mkdir -p "$stage/runtime/bin"
for tool in /usr/bin/time; do
    if [[ -x "$tool" ]]; then
        cp "$tool" "$stage/runtime/bin/"
    else
        printf 'tinyrocq: warning: %s not found in the image, skipping\n' "$tool" >&2
    fi
done

printf 'tinyrocq: installing launchers ...\n' >&2
sed 's#__COQ_PORTABLE_BIN__#coqc#g' "$launcher_src" > "$stage/coq"
chmod 755 "$stage/coq"
sed 's#__COQ_PORTABLE_BIN__#coqtop#g' "$launcher_src" > "$stage/coqtop"
chmod 755 "$stage/coqtop"

printf 'tinyrocq: listing installed Coq libraries ...\n' >&2
trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }
declare -A pkg_version
declare -A pkg_license
declare -A pkg_synopsis
declare -A has_rocq
while IFS=$'\t' read -r name version license synopsis; do
    name="$(trim "$name")"
    pkg_version["$name"]="$(trim "$version")"
    pkg_license["$name"]="$(trim "$license")"
    pkg_synopsis["$name"]="$(trim "$synopsis")"
    if [[ "$name" == rocq-* ]]; then
        has_rocq["${name#rocq-}"]=1
    fi
done < <(opam exec -- opam list --installed --columns=name,version,license:,synopsis --separator=$'\t' "coq-*" "rocq-*" 2>/dev/null \
    | tail -n +3)

lib_lines=()
manifest_lines=()
license_lines=()
for name in "${!pkg_synopsis[@]}"; do
    # coq-serapi's files are deliberately excluded from this bundle
    # entirely (see the rsync excludes above) - never claim it's present.
    [[ "$name" != coq-serapi ]] || continue

    # MANIFEST.txt/THIRD-PARTY-LICENSES.txt are a complete record of
    # what's actually installed, coq-core/coq-stdlib included (core
    # profile has nothing else, and an empty manifest wouldn't be one).
    manifest_lines+=("${name}	${pkg_version[$name]}")
    license_lines+=("${name}	${pkg_version[$name]}	${pkg_license[$name]:-unknown}")

    case "$name" in
        # The README's prose list is about *libraries*, so leave the
        # compiler/stdlib itself out of it.
        coq-core | coq-stdlib) continue ;;
    esac
    if [[ "$name" == coq-* && -n "${has_rocq[${name#coq-}]:-}" ]]; then
        # The Coq -> Rocq rename left this as a thin "Compatibility
        # package" stub; list the real rocq-* package instead.
        continue
    fi
    lib_lines+=("- ${name} ${pkg_version[$name]} - ${pkg_synopsis[$name]}")
done
if [[ "${#lib_lines[@]}" -gt 0 ]]; then
    readonly lib_list="$(printf '%s\n' "${lib_lines[@]}" | sort)"
else
    readonly lib_list="(none - this is the core profile: just upstream Coq and its standard library)"
fi

# The coq-*/rocq-* query above only covers the Coq libraries themselves -
# it misses every non-coq-prefixed OCaml-ecosystem package those depend
# on and that still has files under $stage/lib/ after trimming (zarith,
# elpi, findlib, menhir, ...). opam's own install convention puts a
# package's files under lib/<package-name>/, so check each top-level
# lib/ directory still present against the real opam package of the same
# name, for a license record that matches what's actually shipped rather
# than an a priori guess at what "the Coq libraries" depend on.
printf 'tinyrocq: listing bundled OCaml-ecosystem packages ...\n' >&2
for dir in "$stage"/lib/*/; do
    pkgname="$(basename "$dir")"
    [[ -z "${pkg_synopsis[$pkgname]:-}" ]] || continue
    name=""
    IFS=$'\t' read -r name version license synopsis < <(
        opam exec -- opam list --installed --columns=name,version,license:,synopsis \
            --separator=$'\t' "$pkgname" 2>/dev/null | tail -n +3 | head -n1
    ) || true
    [[ -n "${name:-}" ]] || continue
    name="$(trim "$name")"
    manifest_lines+=("${name}	$(trim "$version")")
    license_lines+=("${name}	$(trim "$version")	$(trim "${license:-unknown}")")
done

printf '%s\n' "${manifest_lines[@]}" | sort -u > "$stage/MANIFEST.txt"
{
    printf '# name\tversion\tlicense\n'
    printf '%s\n' "${license_lines[@]}" | sort -u
} > "$stage/THIRD-PARTY-LICENSES.txt"

cat > "$stage/README.txt" <<EOF
TinyRocq ${coq_version} (${profile})
======================================

Self-contained: no Docker, opam, sudo, installation step, or network
connection required to run this on another compatible Linux machine.

Usage
-----

    ./coq --version
    ./coq path/to/proof.v
    ./coq -Q theories MyProject theories/Main.v

    ./coqtop                              # interactive REPL

This directory is relocatable: move or copy it anywhere and ./coq /
./coqtop keep working.

Requirements
------------

- Linux, x86_64, with glibc >= ${min_glibc#GLIBC_} or newer (derived from
  the versioned symbols this bundle's binaries actually require, not
  assumed).
- For QuickChick's extraction-and-run feature specifically: a C compiler
  toolchain (cc/gcc, ld, as) must be present on PATH. QuickChick compiles
  and executes extracted OCaml/C code at proof-check time, so this is a
  genuine runtime dependency, not an install-time one. (This matches a
  documented limitation of upstream Coq Platform's own prebuilt binaries.)

Everything else needed to run coqc - the OCaml toolchain, findlib, and Coq
itself - is bundled under bin/, lib/, and share/, along with these Coq
libraries (derived from this bundle's own opam switch, not hand-maintained):

$lib_list

MANIFEST.txt lists every bundled library with its exact version (one per
line, tab-separated); THIRD-PARTY-LICENSES.txt adds each one's declared
license identifier. Both are generated the same way as this list, not
hand-maintained.

Trimmed from this bundle to save space, since this wrapper only runs coqc
(not an IDE): the coq-serapi and coqide/coqidetop protocol servers used by
some editor integrations, bytecode (.byte) duplicates of tools whose native
.opt build is used instead, build-only tooling (dune, ocamldebug, the
interactive toplevel, .cmt/.cmti type-annotation files, ppx preprocessors,
ocamldoc, the OCaml compiler-as-a-library dev kit), and Coq's own plugin
.a/.cma static archives (their .cmxs - what's actually loaded at runtime -
are kept).
EOF

printf 'tinyrocq: wrote %s (profile=%s)\n' "$stage" "$profile" >&2
