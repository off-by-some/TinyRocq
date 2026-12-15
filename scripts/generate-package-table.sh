#!/usr/bin/env bash
#
# Lists every Coq/Rocq library in the active opam switch - not just this
# repo's own install pins, since this also picks up transitive
# dependencies (Mathematical Components' own constituent libraries, for
# instance, install under their own coq-mathcomp-*/rocq-mathcomp-*
# names). Run inside a container with the sdk switch active; reads
# nothing from, and writes nothing to, the host.
#
# Two consumers, two output formats:
#   --format markdown (default)  README.md's "SDK libraries" table
#   --format text                README.txt's plain-text listing,
#                                 generated inline by package-stage.sh
#
# coq-core/coq-stdlib are upstream Coq itself, present in both profiles,
# so they're left out of what's meant to be a list of what the sdk
# profile adds. coq-serapi is excluded too, since package-stage.sh trims
# its files from the shipped bundle. Mathematical Components (and a
# few others) renamed their packages from coq-* to rocq-*, leaving the
# old coq-* names installed as thin compatibility stubs (synopsis
# "Compatibility package for rocq-...") rather than removing them;
# querying both namespaces and preferring the rocq-* name whenever both
# are present avoids listing the same library twice, once usefully and
# once not.

set -euo pipefail

format=markdown
case "${1:-}" in
    --format)
        format="${2:-}"
        ;;
    "") ;;
    *)
        printf 'generate-package-table.sh: unknown argument %s\n' "$1" >&2
        exit 64
        ;;
esac
case "$format" in
    markdown | text) ;;
    *)
        printf 'generate-package-table.sh: --format must be "markdown" or "text" (got %s)\n' "$format" >&2
        exit 64
        ;;
esac

opam list --installed --short --color=never \
    --normalise \
    --columns=name,version,doc:,homepage:,synopsis: \
    --separator="$(printf '\t')" \
    'coq-*' 'rocq-*' |
    LC_ALL=C sort |
    awk -F '\t' -v format="$format" '
    function trim(s) {
        gsub(/^[ \t]+|[ \t]+$/, "", s)
        return s
    }
    function url(value) {
        if (match(value, /https?:\/\/[^"[:space:]]+/))
            return substr(value, RSTART, RLENGTH)
        return ""
    }

    # opam pads name/version to a fixed column width to align its own
    # table output; strip that before any comparison, or exact-name
    # exclusions below and the rocq-dedup lookup both silently fail.
    { $1 = trim($1); $2 = trim($2) }

    $1 == "coq-core" || $1 == "coq-stdlib" || $1 == "coq-serapi" { next }

    {
        n++
        name[n] = $1
        version[n] = $2
        doc[n] = $3
        homepage[n] = $4
        synopsis[n] = $5
        if ($1 ~ /^rocq-/) has_rocq[$1] = 1
    }

    END {
        if (format == "markdown") {
            print "| Package | Version | Description | Documentation |"
            print "| --- | --- | --- | --- |"
        }

        rows = 0
        for (i = 1; i <= n; i++) {
            pkg = name[i]
            if (pkg ~ /^coq-/) {
                real = pkg
                sub(/^coq-/, "rocq-", real)
                if (real in has_rocq)
                    continue
            }
            rows++

            description = synopsis[i]
            gsub(/^[[:space:]"]+|[[:space:]"]+$/, "", description)
            gsub(/\\"/, "\"", description)

            d = url(doc[i])
            h = url(homepage[i])
            link = (d != "") ? d : h

            if (format == "markdown") {
                gsub(/\|/, "\\&#124;", description)
                doclink = (d != "") ? "[Documentation](" d ")" : (h != "") ? "[Homepage](" h ")" : "\xe2\x80\x94"
                printf "| `%s` | `%s` | %s | %s |\n", pkg, version[i], description, doclink
            } else {
                printf "- %s %s - %s\n", pkg, version[i], description
                if (link != "")
                    printf "  %s\n", link
            }
        }

        if (format == "text" && rows == 0)
            print "(none - this is the core profile: just upstream Coq and its standard library)"
    }'
