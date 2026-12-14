#!/bin/sh
#
# Portable launcher for __COQ_PORTABLE_BIN__. Runs entirely from this
# bundle: no Docker, opam, sudo, or network access required. Relocatable -
# this directory can be moved or copied anywhere on a compatible Linux
# x86_64 machine. Packaged as both ./coq (-> coqc) and ./coqtop from this
# same template.
#
# POSIX sh only (no bashisms: no [[, no arrays, no ${BASH_SOURCE}) so this
# also runs under BusyBox's sh with no real bash/dash needed - that keeps
# the scratch-based Docker images down to busybox + glibc + the proof
# environment itself.

set -eu

case "$0" in
    */*) dir="${0%/*}" ;;
    *) dir="." ;;
esac
ROOT="$(cd -- "$dir" && pwd -P)"

# findlib.conf and ld.conf bake in this bundle's own install path (findlib's
# package search path, and ocamlrun's dllib search path). They're
# regenerated from their *.in templates into $TMPDIR (not in place under
# $ROOT) on every run, so the bundle keeps working no matter where it's
# extracted, moved, or mounted to - including read-only, e.g. a container
# run with --read-only plus a writable /tmp.
#
# (Left behind in $TMPDIR after each run rather than cleaned up on exit:
# the final line below execs the real binary in this process's place, so
# a normal shell EXIT trap never fires - and that's deliberate, so signals
# go straight to coqc/coqtop instead of through a wrapper.)
#
# findlib derives ld.conf's location from OCaml's compiled-in
# standard_library default rather than $OCAMLLIB, so that default (still
# pointing at the build-time path) has to be overridden explicitly via
# ldconf= - tools QuickChick shells out to (ocamlbuild in particular) run
# with a trimmed environment that drops $OCAMLLIB before this point.
tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/tinyrocq.XXXXXX")"
sed "s#__COQ_PORTABLE_ROOT__#$ROOT#g" "$ROOT/lib/findlib.conf.in" > "$tmpdir/findlib.conf"
printf 'ldconf="%s/ld.conf"\n' "$tmpdir" >> "$tmpdir/findlib.conf"
sed "s#__COQ_PORTABLE_ROOT__#$ROOT#g" "$ROOT/lib/ocaml/ld.conf.in" > "$tmpdir/ld.conf"

unset OPAMROOT OPAM_SWITCH_PREFIX 2>/dev/null || true

PATH="$ROOT/runtime/bin:$ROOT/bin:$PATH"
COQLIB="$ROOT/lib/coq/"
COQCORELIB="$ROOT/lib/coq-core/"
OCAMLFIND="$ROOT/bin/ocamlfind"
OCAMLFIND_CONF="$tmpdir/findlib.conf"
OCAMLPATH="$ROOT/lib"
OCAMLLIB="$ROOT/lib/ocaml"
CAML_LD_LIBRARY_PATH="$ROOT/lib/ocaml/stublibs"
LD_LIBRARY_PATH="$ROOT/runtime/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
# Lets gcc/ld find bundled libraries (e.g. libgmp) at native-link time, for
# QuickChick's extraction-and-run feature.
LIBRARY_PATH="$ROOT/runtime/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
export PATH COQLIB COQCORELIB OCAMLFIND OCAMLFIND_CONF OCAMLPATH OCAMLLIB \
    CAML_LD_LIBRARY_PATH LD_LIBRARY_PATH LIBRARY_PATH

exec "$ROOT/bin/__COQ_PORTABLE_BIN__" "$@"
