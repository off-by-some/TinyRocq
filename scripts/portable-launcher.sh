#!/usr/bin/env bash
#
# Portable launcher for __COQ_PORTABLE_BIN__. Runs entirely from this
# bundle: no Docker, opam, sudo, or network access required. Relocatable -
# this directory can be moved or copied anywhere on a compatible Linux
# x86_64 machine. Packaged as both ./coq (-> coqc) and ./coqtop from this
# same template.

set -Eeuo pipefail

readonly ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

# findlib.conf and ld.conf bake in this bundle's own install path (findlib's
# package search path, and ocamlrun's dllib search path). They're
# regenerated from their *.in templates on every run so the bundle keeps
# working no matter where it's extracted or moved to.
#
# findlib derives ld.conf's location from OCaml's compiled-in
# standard_library default rather than $OCAMLLIB, so that default (still
# pointing at the image's build-time path) has to be overridden explicitly
# via ldconf= - tools QuickChick shells out to (ocamlbuild in particular)
# run with a trimmed environment that drops $OCAMLLIB before this point.
sed "s#__COQ_PORTABLE_ROOT__#$ROOT#g" "$ROOT/lib/findlib.conf.in" > "$ROOT/lib/findlib.conf"
printf 'ldconf="%s/lib/ocaml/ld.conf"\n' "$ROOT" >> "$ROOT/lib/findlib.conf"
sed "s#__COQ_PORTABLE_ROOT__#$ROOT#g" "$ROOT/lib/ocaml/ld.conf.in" > "$ROOT/lib/ocaml/ld.conf"

unset OPAMROOT OPAM_SWITCH_PREFIX

export PATH="$ROOT/runtime/bin:$ROOT/bin:$PATH"
export COQLIB="$ROOT/lib/coq/"
export COQCORELIB="$ROOT/lib/coq-core/"
export OCAMLFIND="$ROOT/bin/ocamlfind"
export OCAMLFIND_CONF="$ROOT/lib/findlib.conf"
export OCAMLPATH="$ROOT/lib"
export OCAMLLIB="$ROOT/lib/ocaml"
export CAML_LD_LIBRARY_PATH="$ROOT/lib/ocaml/stublibs"
export LD_LIBRARY_PATH="$ROOT/runtime/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
# Lets gcc/ld find bundled libraries (e.g. libgmp) at native-link time, for
# QuickChick's extraction-and-run feature.
export LIBRARY_PATH="$ROOT/runtime/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"

exec "$ROOT/bin/__COQ_PORTABLE_BIN__" "$@"
