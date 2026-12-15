#!/usr/bin/env bash
#
# Exercises a portable bundle (from `build --portable`) against the
# fixtures under tests/portable/fixtures: importing every bundled
# library, running tactics from dynamically loaded plugins, QuickChick,
# Extraction, a multi-file project, and coqtop. Takes the bundle as a
# directory or a .tar.zst; with no argument, uses the single tarball
# under dist/ if there is exactly one. Extracting a .tar.zst needs
# `zstd` on this machine's PATH (the bundle itself needs no such thing
# once extracted).
#
# Profile-aware: the "core" profile only ships upstream Coq, none of the
# extra SDK libraries - this script reads the bundle's own MANIFEST.txt
# to decide which fixtures even apply, rather than assuming one profile.
#
# Deliberately only ever execs the bundle's own ./coq - no opam, no Docker -
# so this verifies the same thing a user on a bare target machine would get.

set -Eeuo pipefail

readonly script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly repo_dir="$(cd -- "$script_dir/.." && pwd -P)"
readonly fixtures_dir="$repo_dir/tests/portable/fixtures"

input="${1:-}"
if [[ -z "$input" ]]; then
    mapfile -t candidates < <(find "$repo_dir/dist" -maxdepth 1 -name '*.tar.zst' 2>/dev/null)
    if [[ ${#candidates[@]} -ne 1 ]]; then
        printf 'usage: %s <bundle-dir-or-tarball.tar.zst>\n' "$0" >&2
        printf '(found %d tarballs under dist/ - name one explicitly)\n' "${#candidates[@]}" >&2
        exit 64
    fi
    input="${candidates[0]}"
fi

work="$(mktemp -d)"
extracted=""
cleanup() { rm -rf "$work" "$extracted"; }
trap cleanup EXIT

if [[ -d "$input" ]]; then
    bundle="$input"
elif [[ -f "$input" ]]; then
    if ! command -v zstd >/dev/null 2>&1; then
        printf '%s: extracting a .tar.zst needs zstd on PATH\n' "$0" >&2
        exit 127
    fi
    extracted="$(mktemp -d)"
    zstd -dc "$input" | tar -xf - -C "$extracted"
    mapfile -t top < <(find "$extracted" -mindepth 1 -maxdepth 1)
    if [[ ${#top[@]} -ne 1 ]]; then
        printf '%s: expected exactly one top-level directory in the tarball\n' "$input" >&2
        exit 1
    fi
    bundle="${top[0]}"
else
    printf '%s: not found\n' "$input" >&2
    exit 1
fi

coq="$bundle/coq"
if [[ ! -x "$coq" ]]; then
    printf '%s: no executable ./coq launcher found\n' "$bundle" >&2
    exit 1
fi

sdk=false
if [[ -f "$bundle/MANIFEST.txt" ]] && grep -q '^coq-quickchick' "$bundle/MANIFEST.txt"; then
    sdk=true
fi

printf 'coq: testing bundle at %s (profile: %s)\n\n' "$bundle" "$([[ "$sdk" == true ]] && echo sdk || echo core)" >&2

pass=0
fail=0
skip=0

run() {
    local name="$1" file="$2"
    printf -- '--- %s ---\n' "$name"
    if "$coq" -Q "$work" Proj "$work/$file" > "$work/$file.log" 2>&1; then
        printf 'PASS: %s\n\n' "$name"
        pass=$((pass + 1))
    else
        printf 'FAIL: %s\n' "$name"
        tail -n 20 "$work/$file.log" | sed 's/^/    /'
        printf '\n'
        fail=$((fail + 1))
    fi
}

skip_test() {
    local name="$1" reason="$2"
    printf -- '--- %s ---\n' "$name"
    printf 'SKIP: %s (%s)\n\n' "$name" "$reason"
    skip=$((skip + 1))
}

cp "$fixtures_dir"/*.v "$work/"

# Core (upstream Coq only) vs SDK (+ every extra library) - these are all
# core-coq functionality (ltac/ltac2/micromega/ring/btauto/firstorder are
# bundled with coq-core itself, not separate opam packages), so they're
# exercised regardless of profile.
printf '=== tactics from dynamically loaded plugins ===\n\n'
run "plugin tactics (lia/ring/btauto/firstorder/ltac2)" "plugins_tactics.v"

printf '=== extraction to OCaml ===\n\n'
run "Extraction vernacular" "extraction.v"

printf '=== compiling multiple interdependent .v files ===\n\n'
printf -- '--- multi-file project (a.v then b.v, via -Q) ---\n'
if "$coq" -Q "$work" Proj "$work/multifile_a.v" > "$work/multifile.log" 2>&1 \
    && "$coq" -Q "$work" Proj "$work/multifile_b.v" >> "$work/multifile.log" 2>&1; then
    printf 'PASS: multi-file project\n\n'
    pass=$((pass + 1))
else
    printf 'FAIL: multi-file project\n'
    tail -n 20 "$work/multifile.log" | sed 's/^/    /'
    printf '\n'
    fail=$((fail + 1))
fi

printf '=== coqtop (interactive REPL) ===\n\n'
printf -- '--- coqtop batch input ---\n'
coqtop="$bundle/coqtop"
if [[ -x "$coqtop" ]] \
    && printf 'Check 1 + 1.\nQuit.\n' | "$coqtop" > "$work/coqtop.log" 2>&1 \
    && grep -q ': nat' "$work/coqtop.log"; then
    printf 'PASS: coqtop batch input\n\n'
    pass=$((pass + 1))
else
    printf 'FAIL: coqtop batch input\n'
    tail -n 20 "$work/coqtop.log" 2>/dev/null | sed 's/^/    /'
    printf '\n'
    fail=$((fail + 1))
fi

# SDK-only: every extra library, and QuickChick.
if $sdk; then
    printf '=== importing each bundled library (sdk) ===\n\n'
    for lib in \
        mathcomp_ssreflect mathcomp_analysis mathcomp_finmap \
        mathcomp_algebra_tactics mathcomp_zify mathcomp_multinomials mathcomp_word \
        coquelicot flocq equations stdpp extlib \
        bignums hierarchy_builder simple_io elpi aac_tactics itauto hammer interval \
        infotheo relation_algebra \
    ; do
        run "library: $lib" "lib_$lib.v"
    done

    printf '=== QuickChick property testing ===\n\n'
    if command -v cc >/dev/null 2>&1 || command -v gcc >/dev/null 2>&1; then
        run "QuickCheck prop_add_comm" "quickchick_prop.v"
    else
        skip_test "QuickCheck prop_add_comm" "no C toolchain (cc/gcc) on PATH - a documented bundle requirement, not a packaging defect"
    fi
else
    printf '=== core profile: skipping SDK-only library/QuickChick fixtures ===\n\n'
fi

printf '=== summary: %d passed, %d failed, %d skipped ===\n' "$pass" "$fail" "$skip"

[[ "$fail" -eq 0 ]]
