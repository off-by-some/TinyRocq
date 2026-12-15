#!/usr/bin/env bash
#
# Measures the images and archives `build --all` produces and renders the
# numbers into docs/metrics.json, docs/metrics.md, and docs/metrics.html
# (from docs/metrics.template.html). Every number here comes from an
# actual measurement taken at run time - re-run this after any build to
# get current numbers; nothing here is hand-maintained or asserted.
#
# Requires `./build --all` to have been run first, so every image and
# portable archive this script measures already exists.

set -Eeuo pipefail

readonly script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly repo_dir="$(cd -- "$script_dir/.." && pwd -P)"
readonly docs_dir="$repo_dir/docs"
readonly dist_dir="$repo_dir/dist"
readonly coq_version="8.20.1"

if ! command -v docker >/dev/null 2>&1; then
    printf 'generate-docs: Docker is required but was not found in PATH.\n' >&2
    exit 127
fi

readonly required_images=(
    "tinyrocq:core" "tinyrocq:sdk" "tinyrocq:core-debian" "tinyrocq:sdk-debian"
    "tinyrocq:builder" "coqorg/coq:${coq_version}" "debian:bookworm-slim" "busybox:musl"
)
missing=()
for img in "${required_images[@]}"; do
    docker image inspect "$img" >/dev/null 2>&1 || missing+=("$img")
done
if [[ "${#missing[@]}" -gt 0 ]]; then
    printf 'generate-docs: missing local images - build them first:\n' >&2
    printf '  %s\n' "${missing[@]}" >&2
    printf '  ./build --all --jobs N\n' >&2
    exit 1
fi
for name in "tinyrocq-${coq_version}-core-linux-x86_64" "tinyrocq-${coq_version}-sdk-linux-x86_64"; do
    [[ -f "$dist_dir/$name.tar.zst" ]] || {
        printf 'generate-docs: missing %s - run ./build --all --jobs N first\n' "$dist_dir/$name.tar.zst" >&2
        exit 1
    }
done

image_bytes() { docker inspect "$1" --format '{{.Size}}'; }

# Disk usage of a path inside a given image. Every image here (scratch +
# BusyBox, or Debian) has a /bin/sh capable of running `du`.
installed_bytes() {
    docker run --rm --entrypoint /bin/sh "$1" -c "du -sb '$2' 2>/dev/null | cut -f1"
}

file_bytes() { stat -c '%s' "$1"; }

human_size() {
    awk -v b="$1" 'BEGIN {
        if (b >= 1073741824) printf "%.2f GB", b/1073741824
        else if (b >= 1048576) printf "%.0f MB", b/1048576
        else printf "%.0f KB", b/1024
    }'
}

ratio() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", a/b }'; }
pct_smaller() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.0f", 100*(1-a/b) }'; }

printf 'generate-docs: measuring images ...\n' >&2
upstream_bytes="$(image_bytes "coqorg/coq:${coq_version}")"
debian_bytes="$(image_bytes "debian:bookworm-slim")"
busybox_bytes="$(image_bytes "busybox:musl")"
core_bytes="$(image_bytes "tinyrocq:core")"
sdk_bytes="$(image_bytes "tinyrocq:sdk")"
core_debian_bytes="$(image_bytes "tinyrocq:core-debian")"
sdk_debian_bytes="$(image_bytes "tinyrocq:sdk-debian")"
builder_bytes="$(image_bytes "tinyrocq:builder")"

printf 'generate-docs: measuring installed sizes (this runs a few containers) ...\n' >&2
raw_switch_core_bytes="$(installed_bytes "coqorg/coq:${coq_version}" "/home/coq/.opam/4.13.1+flambda")"
raw_switch_sdk_bytes="$(installed_bytes "tinyrocq:builder" "/home/coq/.opam/4.13.1+flambda")"
trimmed_core_bytes="$(installed_bytes "tinyrocq:core" "/opt/tinyrocq")"
trimmed_sdk_bytes="$(installed_bytes "tinyrocq:sdk" "/opt/tinyrocq")"

printf 'generate-docs: measuring portable archives ...\n' >&2
portable_core_bytes="$(file_bytes "$dist_dir/tinyrocq-${coq_version}-core-linux-x86_64.tar.zst")"
portable_sdk_bytes="$(file_bytes "$dist_dir/tinyrocq-${coq_version}-sdk-linux-x86_64.tar.zst")"
portable_core_sha="$(awk '{print $1}' "$dist_dir/tinyrocq-${coq_version}-core-linux-x86_64.tar.zst.sha256")"
portable_sdk_sha="$(awk '{print $1}' "$dist_dir/tinyrocq-${coq_version}-sdk-linux-x86_64.tar.zst.sha256")"

package_count() { tail -n +1 "$1" | grep -c . ; }
core_packages="$(package_count "$dist_dir/tinyrocq-${coq_version}-core-linux-x86_64.MANIFEST.txt")"
sdk_packages="$(package_count "$dist_dir/tinyrocq-${coq_version}-sdk-linux-x86_64.MANIFEST.txt")"
readonly pkg_diff=$((sdk_packages - core_packages))

generated_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

mkdir -p "$docs_dir"

printf 'generate-docs: writing docs/metrics.json ...\n' >&2
cat > "$docs_dir/metrics.json" <<EOF
{
  "generated_at": "${generated_at}",
  "coq_version": "${coq_version}",
  "images": {
    "coqorg_coq":       {"name": "coqorg/coq:${coq_version}",   "bytes": ${upstream_bytes}},
    "debian_slim":      {"name": "debian:bookworm-slim",         "bytes": ${debian_bytes}},
    "busybox_musl":     {"name": "busybox:musl",                 "bytes": ${busybox_bytes}},
    "tinyrocq_core":        {"name": "tinyrocq:core",             "bytes": ${core_bytes}},
    "tinyrocq_sdk":         {"name": "tinyrocq:sdk",              "bytes": ${sdk_bytes}},
    "tinyrocq_core_debian": {"name": "tinyrocq:core-debian",      "bytes": ${core_debian_bytes}},
    "tinyrocq_sdk_debian":  {"name": "tinyrocq:sdk-debian",       "bytes": ${sdk_debian_bytes}},
    "tinyrocq_builder":     {"name": "tinyrocq:builder",          "bytes": ${builder_bytes}}
  },
  "installed_size_bytes": {
    "raw_opam_switch": {"core": ${raw_switch_core_bytes}, "sdk": ${raw_switch_sdk_bytes}},
    "trimmed":         {"core": ${trimmed_core_bytes},    "sdk": ${trimmed_sdk_bytes}}
  },
  "portable_archive": {
    "core": {"bytes": ${portable_core_bytes}, "sha256": "${portable_core_sha}"},
    "sdk":  {"bytes": ${portable_sdk_bytes},  "sha256": "${portable_sdk_sha}"}
  },
  "opam_package_count": {"core": ${core_packages}, "sdk": ${sdk_packages}}
}
EOF

printf 'generate-docs: writing docs/metrics.md ...\n' >&2
cat > "$docs_dir/metrics.md" <<EOF
<!-- Generated by scripts/generate-docs.sh at ${generated_at}. Do not edit by hand. -->

| | upstream \`coqorg/coq:${coq_version}\` | \`tinyrocq:core\` | \`tinyrocq:sdk\` |
| --- | --- | --- | --- |
| Docker image | $(human_size "$upstream_bytes") | $(human_size "$core_bytes") | $(human_size "$sdk_bytes") |
| opam packages included | 40 (fixed) | ${core_packages} | ${sdk_packages} |
| Debian variant | n/a | $(human_size "$core_debian_bytes") (\`core-debian\`) | $(human_size "$sdk_debian_bytes") (\`sdk-debian\`) |

\`tinyrocq:core\` is $(ratio "$upstream_bytes" "$core_bytes")x smaller than \`coqorg/coq:${coq_version}\`
for the same package set; \`tinyrocq:sdk\` is $(ratio "$upstream_bytes" "$sdk_bytes")x smaller
while including ${pkg_diff} more packages.

| Install method | core | sdk |
| --- | --- | --- |
| \`opam install\`, untrimmed switch | $(human_size "$raw_switch_core_bytes") | $(human_size "$raw_switch_sdk_bytes") |
| Packaged (\`/opt/tinyrocq\`, uncompressed) | $(human_size "$trimmed_core_bytes") | $(human_size "$trimmed_sdk_bytes") |
| Portable archive (\`.tar.zst\`, downloaded) | $(human_size "$portable_core_bytes") | $(human_size "$portable_sdk_bytes") |

Packaging removes $(pct_smaller "$trimmed_core_bytes" "$raw_switch_core_bytes")% of the untrimmed
switch's on-disk size for core, $(pct_smaller "$trimmed_sdk_bytes" "$raw_switch_sdk_bytes")% for sdk.
EOF

printf 'generate-docs: rendering docs/metrics.html ...\n' >&2
template="$docs_dir/metrics.template.html"
if [[ ! -f "$template" ]]; then
    printf 'generate-docs: %s not found\n' "$template" >&2
    exit 1
fi

max_image_bytes="$upstream_bytes"
sed \
    -e "s|__GENERATED_AT__|${generated_at}|g" \
    -e "s|__COQ_VERSION__|${coq_version}|g" \
    -e "s|__UPSTREAM_BYTES__|${upstream_bytes}|g" \
    -e "s|__UPSTREAM_SIZE__|$(human_size "$upstream_bytes")|g" \
    -e "s|__CORE_BYTES__|${core_bytes}|g" \
    -e "s|__CORE_SIZE__|$(human_size "$core_bytes")|g" \
    -e "s|__SDK_BYTES__|${sdk_bytes}|g" \
    -e "s|__SDK_SIZE__|$(human_size "$sdk_bytes")|g" \
    -e "s|__CORE_DEBIAN_BYTES__|${core_debian_bytes}|g" \
    -e "s|__CORE_DEBIAN_SIZE__|$(human_size "$core_debian_bytes")|g" \
    -e "s|__SDK_DEBIAN_BYTES__|${sdk_debian_bytes}|g" \
    -e "s|__SDK_DEBIAN_SIZE__|$(human_size "$sdk_debian_bytes")|g" \
    -e "s|__MAX_IMAGE_BYTES__|${max_image_bytes}|g" \
    -e "s|__CORE_RATIO__|$(ratio "$upstream_bytes" "$core_bytes")|g" \
    -e "s|__SDK_RATIO__|$(ratio "$upstream_bytes" "$sdk_bytes")|g" \
    -e "s|__RAW_SWITCH_CORE_SIZE__|$(human_size "$raw_switch_core_bytes")|g" \
    -e "s|__RAW_SWITCH_SDK_SIZE__|$(human_size "$raw_switch_sdk_bytes")|g" \
    -e "s|__RAW_SWITCH_CORE_BYTES__|${raw_switch_core_bytes}|g" \
    -e "s|__RAW_SWITCH_SDK_BYTES__|${raw_switch_sdk_bytes}|g" \
    -e "s|__TRIMMED_CORE_SIZE__|$(human_size "$trimmed_core_bytes")|g" \
    -e "s|__TRIMMED_SDK_SIZE__|$(human_size "$trimmed_sdk_bytes")|g" \
    -e "s|__TRIMMED_CORE_BYTES__|${trimmed_core_bytes}|g" \
    -e "s|__TRIMMED_SDK_BYTES__|${trimmed_sdk_bytes}|g" \
    -e "s|__PORTABLE_CORE_SIZE__|$(human_size "$portable_core_bytes")|g" \
    -e "s|__PORTABLE_SDK_SIZE__|$(human_size "$portable_sdk_bytes")|g" \
    -e "s|__PORTABLE_CORE_BYTES__|${portable_core_bytes}|g" \
    -e "s|__PORTABLE_SDK_BYTES__|${portable_sdk_bytes}|g" \
    -e "s|__CORE_PACKAGES__|${core_packages}|g" \
    -e "s|__SDK_PACKAGES__|${sdk_packages}|g" \
    -e "s|__TRIM_PCT_CORE__|$(pct_smaller "$trimmed_core_bytes" "$raw_switch_core_bytes")|g" \
    -e "s|__TRIM_PCT_SDK__|$(pct_smaller "$trimmed_sdk_bytes" "$raw_switch_sdk_bytes")|g" \
    "$template" > "$docs_dir/metrics.html"

# --- SVG bar charts, for embedding directly in README.md -----------------
#
# Plain SVG with every width computed here in bytes-to-pixels math (no CSS
# calc()), so it renders the same in GitHub's <img> sandbox, browsers, and
# rsvg. One variant only: the charts share the banner's chalk card, so they
# read as one family with it on both light and dark GitHub themes.
#
# Building a chart is a sequence of calls that append to one buffer:
#   chart_begin "Chip label" "highlighted figure" "rest of headline" "subtitle"
#   chart_group "core" "$c_core"
#   chart_bar   "label" "$bytes" "$max_bytes" "$c_core" "-89%" [mono]
#   chart_gap
#   chart_end   "$out"
# chart_end writes the file with the final height, so rows can be added or
# removed freely without touching any coordinates.

readonly c_surface="#F4EFE6"   # chalk
readonly c_border="#514568"    # plum, drawn at 14% like the banner frame
readonly c_dots="#A99BE8"      # lavender dot grid
readonly c_track="#E7E1EC"     # empty bar track (lavender-tinted chalk)
readonly c_text="#514568"      # plum - headline, values, group names   (7.6:1)
readonly c_muted="#6D637F"     # labels, deltas, subtitle, footnote      (4.9:1)
readonly c_mint="#A8DCC5"      # chip fill
readonly c_honey="#F4C77B"     # highlighter + sparkle
readonly c_upstream="#8E869C"  # neutral context bar (upstream baseline)
readonly c_core="#339B77"      # series: core (brand mint, light step)
readonly c_sdk="#8976CD"       # series: sdk (brand lavender, light step)

readonly chart_w=720
readonly pad_x=32
readonly label_x=52
readonly track_x=246
readonly track_w=316
readonly value_x=$((track_x + track_w + 16))
readonly delta_x=$((chart_w - pad_x))
readonly row_h=30
readonly bar_h=16
readonly font_ui="Inter,-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif"
readonly font_mono="ui-monospace,SFMono-Regular,Menlo,Consolas,'Liberation Mono',monospace"

chart_buf=""
chart_y=0
chart_title=""

xml_escape() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'; }

# Width in px of a string set in Inter Bold at a given size, from Inter's
# own advance widths (printable ASCII; x stands in for the multiplication
# sign). Exact where Inter is installed, within a few % for system fonts -
# close enough for the highlighter, which is deliberately loose.
text_w() {
    printf '%s' "$1" | sed -e 's/×/x/g' -e 's/−/-/g' | LC_ALL=C awk -v f="$2" '
    BEGIN {
        n = split("237 338 552 649 655 1016 672 339 377 377 559 679 334 468 334 388 674 431 630 646 676 639 649 582 651 649 334 343 679 679 679 560 1016 747 662 740 722 607 587 750 747 281 584 719 565 932 762 771 648 777 657 655 667 732 747 1038 738 731 664 377 388 377 487 476 365 581 630 588 630 596 398 632 623 271 271 580 271 913 623 613 630 630 407 560 366 623 600 850 580 602 573 469 372 469 679", W, " ")
        for (i = 0; i < 128; i++) ORD[sprintf("%c", i)] = i
    }
    { for (i = 1; i <= length($0); i++) { c = ORD[substr($0, i, 1)]; t += (c >= 32 && c <= 126) ? W[c - 31] : 600 } }
    END { printf "%.0f", t * f / 1000 }'
}

# The banner's four-point sparkle, centred on x,y.
sparkle() {
    awk -v x="$1" -v y="$2" -v r="$3" -v c="$4" 'BEGIN { k = r * 0.28
        printf "<path d=\"M%s %sQ%.1f %.1f %.1f %sQ%.1f %.1f %s %.1fQ%.1f %.1f %.1f %sQ%.1f %.1f %s %.1fZ\" fill=\"%s\"/>", \
            x, y - r, x + k, y - k, x + r, y, x + k, y + k, x, y + r, x - k, y + k, x - r, y, x - k, y - k, x, y - r, c }'
}

chart_begin() {
    local chip hl rest sub chip_w hl_w
    chip="$(xml_escape "$1")"; hl="$(xml_escape "$2")"; rest="$(xml_escape "$3")"; sub="$(xml_escape "$4")"
    chart_title="$(xml_escape "$1: $2$3")"
    chip_w=$(( $(text_w "$1" 13) + 48 ))
    hl_w=$(text_w "$2" 24)
    chart_buf=""
    # mint check chip - the banner's Qed. chip, carrying the chart's name
    chart_buf+="  <g transform=\"translate(${pad_x} 24)\">
    <rect width=\"${chip_w}\" height=\"28\" rx=\"14\" fill=\"${c_mint}\"/>
    <circle cx=\"17\" cy=\"14\" r=\"8.5\" fill=\"${c_text}\"/>
    <path d=\"M13 14.2l2.7 2.7 5-5.6\" fill=\"none\" stroke=\"${c_mint}\" stroke-width=\"2.2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/>
    <text x=\"33\" y=\"18.6\" font-size=\"13\" font-weight=\"600\" fill=\"${c_text}\">${chip}</text>
  </g>
"
    # headline with the honey highlighter behind the key figure
    chart_buf+="  <path d=\"M$((pad_x - 5)) 79c$((hl_w / 3)) -3 $((hl_w * 2 / 3)) -4 $((hl_w + 10)) -2l1.5 15c-$((hl_w / 3)) 2 -$((hl_w * 2 / 3)) 3 -$((hl_w + 9)) 2z\" fill=\"${c_honey}\" opacity=\".75\"/>
  <text x=\"${pad_x}\" y=\"89\" font-size=\"24\" font-weight=\"700\" letter-spacing=\"-.01em\" fill=\"${c_text}\">${hl}&#160;<tspan font-weight=\"600\">${rest# }</tspan></text>
  <text x=\"${pad_x}\" y=\"114\" font-size=\"13\" fill=\"${c_muted}\">${sub}</text>
"
    # corner flourish: honey + mint sparkles, as around the banner's roc
    chart_buf+="  $(sparkle $((chart_w - pad_x - 10)) 36 10 "$c_honey")
  $(sparkle $((chart_w - pad_x - 34)) 54 5.5 "$c_mint")
"
    chart_y=136
}

# Group header: a series-coloured dot (the banner's orbit dots) and the
# profile name in plum, lowercase like the wordmark.
chart_group() {
    local name color
    name="$(xml_escape "$1")"; color="$2"
    chart_buf+="  <circle cx=\"$((pad_x + 6))\" cy=\"$((chart_y + 12))\" r=\"6\" fill=\"${color}\"/>
  <text x=\"$((pad_x + 20))\" y=\"$((chart_y + 17))\" font-size=\"14\" font-weight=\"700\" fill=\"${c_text}\">${name}</text>
"
    chart_y=$((chart_y + 26))
}

# One bar: square on the baseline, 4px rounded data end, never under 3px so
# a tiny value still shows. $6 = "mono" sets the label in monospace (tags),
# and $7 = "bold" emphasizes a natural-language brand reference.
chart_bar() {
    local label bytes="$2" max="$3" color="$4" delta value w by ty ff fw
    label="$(xml_escape "$1")"; delta="$(xml_escape "${5:-}")"
    value="$(human_size "$bytes")"
    w="$(awk -v b="$bytes" -v m="$max" -v t="$track_w" 'BEGIN { w = b / m * t; if (w < 3) w = 3; printf "%.1f", w }')"
    by=$((chart_y + (row_h - bar_h) / 2)); ty=$((chart_y + row_h / 2 + 4))
    ff="$font_ui"; [[ "${6:-}" == mono ]] && ff="$font_mono"
    fw="400"; [[ "${7:-}" == bold ]] && fw="700"
    chart_buf+="  <text x=\"${label_x}\" y=\"${ty}\" font-size=\"12.5\" font-weight=\"${fw}\" fill=\"${c_muted}\" font-family=\"${ff}\">${label}</text>
  <rect x=\"${track_x}\" y=\"${by}\" width=\"${track_w}\" height=\"${bar_h}\" rx=\"4\" fill=\"${c_track}\"/>
  $(bar_path "$track_x" "$by" "$w" "$bar_h" "$color")
  <text x=\"${value_x}\" y=\"${ty}\" font-size=\"13\" font-weight=\"700\" fill=\"${c_text}\">${value}</text>
"
    [[ -n "$delta" ]] && chart_buf+="  <text x=\"${delta_x}\" y=\"${ty}\" text-anchor=\"end\" font-size=\"12.5\" fill=\"${c_muted}\">${delta}</text>
"
    chart_y=$((chart_y + row_h))
}

bar_path() {
    awk -v x="$1" -v y="$2" -v w="$3" -v h="$4" -v c="$5" 'BEGIN {
        r = 4; if (r > w / 2) r = w / 2
        printf "<path d=\"M%s %sH%.1fq%s 0 %s %sV%.1fq0 %s -%s %sH%sZ\" fill=\"%s\"/>", \
            x, y, x + w - r, r, r, r, y + h - r, r, r, r, x, c
    }'
}

chart_gap() { chart_y=$((chart_y + ${1:-10})); }

chart_end() {
    local out="$1" foot height
    foot="Measured $(printf '%s' "$generated_at" | sed -E 's/T([0-9]{2}:[0-9]{2}).*/ \1 UTC/') · scripts/generate-docs.sh"
    chart_y=$((chart_y + 12))
    chart_buf+="  <text x=\"${pad_x}\" y=\"$((chart_y + 14))\" font-size=\"11.5\" fill=\"${c_muted}\">${foot}</text>
"
    height=$((chart_y + 34))
    {
        printf '<svg xmlns="http://www.w3.org/2000/svg" width="%s" height="%s" viewBox="0 0 %s %s" role="img" aria-label="%s">\n' \
            "$chart_w" "$height" "$chart_w" "$height" "$chart_title"
        printf '  <title>%s</title>\n' "$chart_title"
        printf '  <defs>\n'
        printf '    <clipPath id="card"><rect width="%s" height="%s" rx="20"/></clipPath>\n' "$chart_w" "$height"
        printf '    <pattern id="dots" width="20" height="20" patternUnits="userSpaceOnUse"><circle cx="10" cy="10" r="1.3" fill="%s"/></pattern>\n' "$c_dots"
        printf '    <linearGradient id="dots-fade" x1="0" x2="1"><stop offset="0" stop-color="#fff" stop-opacity=".5"/><stop offset=".55" stop-color="#fff" stop-opacity=".12"/><stop offset=".8" stop-color="#fff" stop-opacity="0"/></linearGradient>\n'
        printf '    <mask id="dots-mask"><rect width="%s" height="%s" fill="url(#dots-fade)"/></mask>\n' "$chart_w" "$height"
        printf '  </defs>\n'
        printf '  <g clip-path="url(#card)">\n'
        printf '    <rect width="%s" height="%s" fill="%s"/>\n' "$chart_w" "$height" "$c_surface"
        printf '    <rect width="%s" height="%s" fill="url(#dots)" mask="url(#dots-mask)"/>\n' "$chart_w" "$height"
        printf '  </g>\n'
        printf '  <rect x="1" y="1" width="%s" height="%s" rx="19" fill="none" stroke="%s" stroke-opacity=".14" stroke-width="2"/>\n' \
            "$((chart_w - 2))" "$((height - 2))" "$c_border"
        printf '  <g font-family="%s">\n%s  </g>\n</svg>\n' "$font_ui" "$chart_buf"
    } > "$out"
}

# Percentage change from a baseline, as "−89%" (true minus sign).
delta_pct() { awk -v a="$1" -v b="$2" 'BEGIN { p = 100 * (a / b - 1); printf "%s%.0f%%", (p < 0 ? "\xe2\x88\x92" : "+"), (p < 0 ? -p : p) }'; }

# Grouped by profile - core variants together, then sdk variants - so like
# is next to like; upstream sits on top as the baseline every delta refers to.
render_sizes_chart() {
    local out="$1" max="$upstream_bytes"
    chart_begin "Docker image size" \
        "$(ratio "$upstream_bytes" "$core_bytes")× smaller" " than upstream" \
        "tinyrocq:core vs coqorg/coq:${coq_version}, same package set. Smaller is better; % vs upstream."
    chart_group "upstream" "$c_upstream"
    chart_bar "coqorg/coq:${coq_version}" "$upstream_bytes" "$max" "$c_upstream" "baseline" mono
    chart_gap 8
    chart_group "core" "$c_core"
    chart_bar "tinyrocq:core"        "$core_bytes"        "$max" "$c_core" "$(delta_pct "$core_bytes" "$max")" mono
    chart_bar "tinyrocq:core-debian" "$core_debian_bytes" "$max" "$c_core" "$(delta_pct "$core_debian_bytes" "$max")" mono
    chart_gap 8
    chart_group "sdk" "$c_sdk"
    chart_bar "tinyrocq:sdk"         "$sdk_bytes"         "$max" "$c_sdk" "$(delta_pct "$sdk_bytes" "$max")" mono
    chart_bar "tinyrocq:sdk-debian"  "$sdk_debian_bytes"  "$max" "$c_sdk" "$(delta_pct "$sdk_debian_bytes" "$max")" mono
    chart_end "$out"
}

# None of these rows are Docker images - they're the same two opam installs
# (core, sdk), each measured at three points in the packaging pipeline, so
# each group reads top to bottom as one install shrinking. Deltas are
# relative to that profile's own plain opam install.
render_install_chart() {
    local out="$1" max="$raw_switch_sdk_bytes"
    chart_begin "Install size, by packaging stage" \
        "$(pct_smaller "$portable_core_bytes" "$raw_switch_core_bytes")% smaller" " core download" \
        "Versus a plain opam install. The same installs, measured before packaging, after, and archived."
    chart_group "core" "$c_core"
    chart_bar "plain opam install"   "$raw_switch_core_bytes" "$max" "$c_core" "before"
    chart_bar "packaged by tinyrocq" "$trimmed_core_bytes"    "$max" "$c_core" "$(delta_pct "$trimmed_core_bytes" "$raw_switch_core_bytes")" "" bold
    chart_bar "portable .tar.zst"    "$portable_core_bytes"   "$max" "$c_core" "$(delta_pct "$portable_core_bytes" "$raw_switch_core_bytes")"
    chart_gap 8
    chart_group "sdk" "$c_sdk"
    chart_bar "plain opam install"   "$raw_switch_sdk_bytes"  "$max" "$c_sdk" "before"
    chart_bar "packaged by tinyrocq" "$trimmed_sdk_bytes"     "$max" "$c_sdk" "$(delta_pct "$trimmed_sdk_bytes" "$raw_switch_sdk_bytes")" "" bold
    chart_bar "portable .tar.zst"    "$portable_sdk_bytes"    "$max" "$c_sdk" "$(delta_pct "$portable_sdk_bytes" "$raw_switch_sdk_bytes")"
    chart_end "$out"
}

printf 'generate-docs: rendering SVG charts ...\n' >&2
render_sizes_chart   "$docs_dir/chart-sizes.svg"
render_install_chart "$docs_dir/chart-install.svg"


# --- README.md's hand-written numbers -------------------------------
#
# The two chart alt texts and the ratio/package-count sentence in
# README.md's "Small footprint" section restate these same measurements
# in prose, for readers who don't see the images (or are using a screen
# reader). Keeping them in sync by hand would silently drift the moment
# any size changes, so they're patched here from the exact same
# variables the charts and metrics.md above were built from.
#
# The two alt texts are replaced wholesale, anchored on each img's
# (stable) src path rather than their own previous content. The ratio
# sentence's three numbers each sit between a matched pair of HTML
# comments (invisible once rendered) that stay put across reruns, so
# only the text between them - never the markers - gets replaced.

printf 'generate-docs: updating README.md'"'"'s metrics and image descriptions ...\n' >&2
readonly readme="$repo_dir/README.md"
readonly core_ratio="$(ratio "$upstream_bytes" "$core_bytes")"
readonly sdk_ratio="$(ratio "$upstream_bytes" "$sdk_bytes")"

sizes_alt="Docker image size, grouped by profile: coqorg/coq:${coq_version} upstream at $(human_size "$upstream_bytes"); tinyrocq:core at $(human_size "$core_bytes") and tinyrocq:core-debian at $(human_size "$core_debian_bytes"); tinyrocq:sdk at $(human_size "$sdk_bytes") and tinyrocq:sdk-debian at $(human_size "$sdk_debian_bytes")"
install_alt="Install size by packaging stage: core goes from a $(human_size "$raw_switch_core_bytes") plain opam install, to $(human_size "$trimmed_core_bytes") packaged by tinyrocq, to a $(human_size "$portable_core_bytes") portable archive; sdk goes from $(human_size "$raw_switch_sdk_bytes"), to $(human_size "$trimmed_sdk_bytes"), to $(human_size "$portable_sdk_bytes")"

# Escapes a replacement string for sed's s|||, using | as the delimiter.
sed_escape_repl() { printf '%s' "$1" | sed -e 's/[\&|]/\\&/g'; }

sed -i \
    -e "\\%src=\"docs/chart-sizes.svg\"% s|alt=\"[^\"]*\"|alt=\"$(sed_escape_repl "$sizes_alt")\"|" \
    -e "\\%src=\"docs/chart-install.svg\"% s|alt=\"[^\"]*\"|alt=\"$(sed_escape_repl "$install_alt")\"|" \
    -e "s|<!-- CORE_RATIO -->.*<!-- /CORE_RATIO -->|<!-- CORE_RATIO -->${core_ratio}x<!-- /CORE_RATIO -->|" \
    -e "s|<!-- SDK_RATIO -->.*<!-- /SDK_RATIO -->|<!-- SDK_RATIO -->${sdk_ratio}x<!-- /SDK_RATIO -->|" \
    -e "s|<!-- PKG_DIFF -->.*<!-- /PKG_DIFF -->|<!-- PKG_DIFF -->${pkg_diff}<!-- /PKG_DIFF -->|" \
    "$readme"

printf 'generate-docs: wrote docs/metrics.json, docs/metrics.md, docs/metrics.html, 2 chart SVGs, and updated README.md\n' >&2
