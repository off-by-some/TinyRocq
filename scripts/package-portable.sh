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
    --exclude='/bin/ocamlobjinfo' \
    "$prefix"/ "$stage"/

# Coq's own plugins (vernac, kernel, tactics, ltac, ssreflect, ...) load at
# runtime via their .cmxs - the matching .a/.cma are only for statically
# linking a *new* OCaml program against Coq as a library, which nothing
# here does (QuickChick's own native-link step only needs zarith and
# unix, both untouched below).
find "$stage/lib/coq-core" \( -name '*.a' -o -name '*.cma' \) -delete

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

printf 'coq: stripping debug symbols from %d ELF files ...\n' \
    "$(tr -cd '\0' < "$elf_list" | wc -c)" >&2
if [[ -s "$elf_list" ]]; then
    xargs -0 -a "$elf_list" -P "$(nproc)" -n 64 strip --strip-unneeded
fi

printf 'coq: templating findlib/ld search paths ...\n' >&2
readonly placeholder='__COQ_PORTABLE_ROOT__'
sed "s#${prefix}#${placeholder}#g" "$stage/lib/findlib.conf" > "$stage/lib/findlib.conf.in"
rm "$stage/lib/findlib.conf"
sed "s#${prefix}#${placeholder}#g" "$stage/lib/ocaml/ld.conf" > "$stage/lib/ocaml/ld.conf.in"
rm "$stage/lib/ocaml/ld.conf"

printf 'coq: auditing relocatability ...\n' >&2
# Any symlink still pointing into the build-time opam root would dangle on
# the target machine.
bad_links="$(find "$stage" -type l -lname "${prefix}/*" 2>/dev/null || true)"
if [[ -n "$bad_links" ]]; then
    printf 'coq: error: absolute symlinks still point into the build prefix:\n%s\n' \
        "$bad_links" >&2
    exit 1
fi
# Dangling symlinks are most likely fallout from one of the --exclude
# rules above removing something another path still links to.
dangling="$(find "$stage" -xtype l 2>/dev/null || true)"
if [[ -n "$dangling" ]]; then
    printf 'coq: warning: dangling symlinks in the bundle:\n%s\n' "$dangling" >&2
fi
# An embedded RPATH/RUNPATH pointing into the build prefix would break at
# the same place the findlib/ld.conf templating below fixes; this bundle
# has never had any (nothing here needs it - see README's Requirements),
# so treat finding one as a packaging regression to investigate, not
# assume is safe to relocate silently.
bad_rpaths="$(xargs -0 -a "$elf_list" readelf -d 2>/dev/null \
    | grep -E 'RPATH|RUNPATH' | grep -F "$prefix" || true)"
if [[ -n "$bad_rpaths" ]]; then
    printf 'coq: error: found RPATH/RUNPATH entries pointing into the build prefix:\n%s\n' \
        "$bad_rpaths" >&2
    exit 1
fi
# Residual text references to the build prefix (outside the .in templates
# below, which intentionally hold one until the launcher resolves it) -
# grep -I skips the now-stripped binaries, so this only catches config or
# script files that would need the same placeholder treatment.
leftover="$(grep -rIlF -- "$prefix" "$stage" 2>/dev/null || true)"
if [[ -n "$leftover" ]]; then
    printf 'coq: warning: files still reference the build prefix as text (not necessarily broken - check each):\n%s\n' \
        "$leftover" >&2
fi

printf 'coq: checking the bundle'"'"'s minimum glibc/libstdc++ versions ...\n' >&2
version_report="$(xargs -0 -a "$elf_list" readelf -V 2>/dev/null \
    | grep -oE '(GLIBC|GLIBCXX|CXXABI)_[0-9]+(\.[0-9]+)*' \
    | sort -t_ -k2 -V -u)"
readonly min_glibc="$(grep '^GLIBC_' <<<"$version_report" | sort -t_ -k2 -V | tail -1)"
if [[ -n "$version_report" ]]; then
    printf 'coq: versioned symbols required: %s\n' "$(tr '\n' ' ' <<<"$version_report")" >&2
fi
rm -f "$elf_list"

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

printf 'coq: installing launchers ...\n' >&2
sed 's#__COQ_PORTABLE_BIN__#coqc#g' "$launcher_src" > "$stage/coq"
chmod 755 "$stage/coq"
sed 's#__COQ_PORTABLE_BIN__#coqtop#g' "$launcher_src" > "$stage/coqtop"
chmod 755 "$stage/coqtop"

printf 'coq: listing installed Coq libraries ...\n' >&2
trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }
declare -A pkg_version
declare -A pkg_synopsis
declare -A has_rocq
while IFS=$'\t' read -r name version synopsis; do
    name="$(trim "$name")"
    pkg_version["$name"]="$(trim "$version")"
    pkg_synopsis["$name"]="$(trim "$synopsis")"
    if [[ "$name" == rocq-* ]]; then
        has_rocq["${name#rocq-}"]=1
    fi
done < <(opam exec -- opam list --installed --columns=name,version,synopsis --separator=$'\t' "coq-*" "rocq-*" 2>/dev/null \
    | tail -n +3)
lib_lines=()
for name in "${!pkg_synopsis[@]}"; do
    case "$name" in
        # Not a "library": the compiler/stdlib itself, or the IDE protocol
        # server whose files this bundle deliberately excludes (see below).
        coq-core | coq-stdlib | coq-serapi) continue ;;
    esac
    if [[ "$name" == coq-* && -n "${has_rocq[${name#coq-}]:-}" ]]; then
        # The Coq -> Rocq rename left this as a thin "Compatibility
        # package" stub; list the real rocq-* package instead.
        continue
    fi
    lib_lines+=("- ${name} ${pkg_version[$name]} - ${pkg_synopsis[$name]}")
done
readonly lib_list="$(printf '%s\n' "${lib_lines[@]}" | sort)"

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
tar \
    --sort=name \
    --mtime="@${SOURCE_DATE_EPOCH:-0}" \
    --owner=0 --group=0 --numeric-owner \
    -C "$out_dir" \
    -cf - "$bundle_name" \
    | zstd -T0 -19 --long=27 -q -f -o "$out_dir/$bundle_name.tar.zst"
(cd "$out_dir" && sha256sum "$bundle_name.tar.zst" > "$bundle_name.tar.zst.sha256")

rm -rf "$stage"

printf 'coq: wrote %s/%s.tar.zst\n' "$out_dir" "$bundle_name" >&2
