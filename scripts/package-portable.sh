#!/usr/bin/env bash
#
# Packages the opam switch baked into this image as a relocatable, offline
# tarball. Runs inside the coq-toolchain container (invoked by `build
# --portable`); not meant to be run on the host.

set -Eeuo pipefail

readonly coq_version="$1"
readonly out_dir="$2"
readonly launcher_src="$3"

readonly arch="$(uname -m)"
readonly bundle_name="coq-${coq_version}-linux-${arch}"
readonly stage="$out_dir/$bundle_name"

readonly prefix="$(opam exec -- opam var prefix)"

rm -rf "$stage"
mkdir -p "$stage"

printf 'coq: staging %s from %s ...\n' "$bundle_name" "$prefix" >&2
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
    "$prefix"/ "$stage"/

# Coq's own plugins (vernac, kernel, tactics, ltac, ssreflect, ...) load at
# runtime via their .cmxs - the matching .a/.cma are only for statically
# linking a *new* OCaml program against Coq as a library, which nothing
# here does (QuickChick's own native-link step only needs zarith and
# unix, both untouched below).
find "$stage/lib/coq-core" \( -name '*.a' -o -name '*.cma' \) -delete

printf 'coq: stripping debug symbols ...\n' >&2
find "$stage" -type f -print0 \
    | xargs -0 -P "$(nproc)" -n1 bash -c '
        strip --strip-unneeded "$0" 2>/dev/null
        true
      '

printf 'coq: templating findlib/ld search paths ...\n' >&2
readonly placeholder='__COQ_PORTABLE_ROOT__'
sed "s#${prefix}#${placeholder}#g" "$stage/lib/findlib.conf" > "$stage/lib/findlib.conf.in"
rm "$stage/lib/findlib.conf"
sed "s#${prefix}#${placeholder}#g" "$stage/lib/ocaml/ld.conf" > "$stage/lib/ocaml/ld.conf.in"
rm "$stage/lib/ocaml/ld.conf"

printf 'coq: bundling runtime libraries ...\n' >&2
mkdir -p "$stage/runtime/lib"
for lib in libgmp.so.10; do
    found="$(find /usr/lib /lib -name "$lib" -print -quit 2>/dev/null)"
    if [[ -z "$found" ]]; then
        printf 'coq: warning: %s not found in the image, skipping\n' "$lib" >&2
        continue
    fi
    real="$(readlink -f "$found")"
    cp "$real" "$stage/runtime/lib/$(basename "$real")"
    ln -s "$(basename "$real")" "$stage/runtime/lib/$lib"
    # Unversioned dev-style symlink: QuickChick's native-link step passes
    # plain -lgmp, which ld only resolves via the unversioned name.
    ln -s "$lib" "$stage/runtime/lib/${lib%.so.*}.so"
done

printf 'coq: bundling runtime tools ...\n' >&2
mkdir -p "$stage/runtime/bin"
for tool in /usr/bin/time; do
    if [[ -x "$tool" ]]; then
        cp "$tool" "$stage/runtime/bin/"
    else
        printf 'coq: warning: %s not found in the image, skipping\n' "$tool" >&2
    fi
done

install -m 755 "$launcher_src" "$stage/coq"

cat > "$stage/README.txt" <<EOF
Portable Coq ${coq_version} (${arch})
======================================

Self-contained: no Docker, opam, sudo, installation step, or network
connection required on the target machine.

Usage
-----

    ./coq --version
    ./coq path/to/proof.v
    ./coq -Q theories MyProject theories/Main.v

This directory is relocatable: move or copy it anywhere and ./coq keeps
working.

Requirements
------------

- Linux, x86_64, with a glibc-based distribution roughly as recent as
  Debian 12 (glibc >= 2.36) or newer.
- For QuickChick's extraction-and-run feature specifically: a C compiler
  toolchain (cc/gcc, ld, as) must be present on PATH. QuickChick compiles
  and executes extracted OCaml/C code at proof-check time, so this is a
  genuine runtime dependency, not an install-time one. (This matches a
  documented limitation of upstream Coq Platform's own prebuilt binaries.)

Everything else needed to run coqc - the OCaml toolchain, findlib, Coq
itself, and every library baked into this image (Mathematical Components,
Coquelicot, Flocq, Equations, stdpp, ExtLib, QuickChick) - is bundled under
bin/, lib/, and share/.

Trimmed from this bundle to save space, since this wrapper only runs coqc
(not an IDE): the coq-serapi and coqide/coqidetop protocol servers used by
some editor integrations, bytecode (.byte) duplicates of tools whose native
.opt build is used instead, build-only tooling (dune, ocamldebug, the
interactive toplevel, .cmt/.cmti type-annotation files, ppx preprocessors,
ocamldoc, the OCaml compiler-as-a-library dev kit), and Coq's own plugin
.a/.cma static archives (their .cmxs - what's actually loaded at runtime -
are kept).
EOF

printf 'coq: packing tarball ...\n' >&2
tar -C "$out_dir" -czf "$out_dir/$bundle_name.tar.gz" "$bundle_name"
(cd "$out_dir" && sha256sum "$bundle_name.tar.gz" > "$bundle_name.tar.gz.sha256")

rm -rf "$stage"

printf 'coq: wrote %s/%s.tar.gz\n' "$out_dir" "$bundle_name" >&2
