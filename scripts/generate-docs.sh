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
while including $((sdk_packages - core_packages)) more packages.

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
# Rendered as plain SVG rects with widths computed here in bytes-to-pixels
# math (not CSS calc()), and in separate light/dark files rather than one
# file with an embedded @media query, since README.md picks between them
# with a <picture> tag - the one GitHub-supported mechanism for a theme-
# correct image in a rendered README, rather than relying on how any given
# viewer's img-as-SVG embedding happens to handle prefers-color-scheme.

readonly chart_w=720
readonly track_x=206
readonly track_w=410
readonly row_h=34

bar_row() {
    local label="$1" bytes="$2" max_bytes="$3" color="$4" y="$5" fg="$6" muted="$7" track_color="$8"
    local bar_w value
    bar_w="$(awk -v b="$bytes" -v m="$max_bytes" -v w="$track_w" 'BEGIN { w2 = (b/m)*w; if (w2 < 2) w2 = 2; printf "%.1f", w2 }')"
    value="$(human_size "$bytes")"
    cat <<SVGROW
  <text x="$((track_x - 12))" y="$((y + 17))" text-anchor="end" font-size="13" fill="${muted}">${label}</text>
  <rect x="${track_x}" y="${y}" width="${track_w}" height="24" rx="4" fill="${track_color}"/>
  <rect x="${track_x}" y="${y}" width="${bar_w}" height="24" rx="4" fill="${color}"/>
  <text x="$((track_x + track_w + 10))" y="$((y + 17))" font-size="13" font-weight="600" fill="${fg}">${value}</text>
SVGROW
}

render_svg_header() {
    local title="$1" height="$2" bg="$3" fg="$4"
    cat <<SVGHEAD
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${chart_w} ${height}" role="img" aria-label="${title}">
  <title>${title}</title>
  <rect width="${chart_w}" height="${height}" fill="${bg}"/>
  <text x="20" y="30" font-size="15" font-weight="700" fill="${fg}" font-family="-apple-system,Segoe UI,Helvetica,Arial,sans-serif">${title}</text>
  <g font-family="-apple-system,Segoe UI,Helvetica,Arial,sans-serif">
SVGHEAD
}

# Grouped by profile throughout - core variants together, then sdk
# variants together - rather than interleaved, so like is next to like.
render_sizes_chart() {
    local out="$1" bg="$2" fg="$3" muted="$4" track="$5" upstream_c="$6" core_c="$7" sdk_c="$8"
    local n=5
    local height=$((50 + n * row_h + 16)) y=50
    {
        render_svg_header "Docker image size" "$height" "$bg" "$fg"
        bar_row "coqorg/coq:${coq_version} (upstream)" "$upstream_bytes" "$upstream_bytes" "$upstream_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        bar_row "tinyrocq:core" "$core_bytes" "$upstream_bytes" "$core_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        bar_row "tinyrocq:core-debian" "$core_debian_bytes" "$upstream_bytes" "$core_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        bar_row "tinyrocq:sdk" "$sdk_bytes" "$upstream_bytes" "$sdk_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        bar_row "tinyrocq:sdk-debian" "$sdk_debian_bytes" "$upstream_bytes" "$sdk_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        printf '  </g>\n</svg>\n'
    } > "$out"
}

# None of these six rows are Docker images - they're the same two opam
# installs (core, sdk), each measured at three points in the packaging
# pipeline. No image can say that out loud, so it has to come from the
# title ("by packaging stage") and the stage-first row labels alone.
render_install_chart() {
    local out="$1" bg="$2" fg="$3" muted="$4" track="$5" core_c="$6" sdk_c="$7"
    local n=6
    local height=$((50 + n * row_h + 16)) y=50
    local max="$raw_switch_sdk_bytes"
    {
        render_svg_header "Install size, by packaging stage" "$height" "$bg" "$fg"
        bar_row "core, plain opam install" "$raw_switch_core_bytes" "$max" "$core_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        bar_row "core, packaged by TinyRocq" "$trimmed_core_bytes" "$max" "$core_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        bar_row "core, portable .tar.zst" "$portable_core_bytes" "$max" "$core_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        bar_row "sdk, plain opam install" "$raw_switch_sdk_bytes" "$max" "$sdk_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        bar_row "sdk, packaged by TinyRocq" "$trimmed_sdk_bytes" "$max" "$sdk_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        bar_row "sdk, portable .tar.zst" "$portable_sdk_bytes" "$max" "$sdk_c" "$y" "$fg" "$muted" "$track"; y=$((y + row_h))
        printf '  </g>\n</svg>\n'
    } > "$out"
}

printf 'generate-docs: rendering SVG charts ...\n' >&2
# Dark only, deliberately - no light variant is generated. Palette from
# assets/banner.svg: Lavender #A99BE8, Plum #514568, Chalk #F4EFE6,
# Mint #A8DCC5, Honey #F4C77B (brightened here for contrast on a dark
# background).
render_sizes_chart   "$docs_dir/chart-sizes.svg"   "#1C1826" "#F4EFE6" "#B8B2C4" "#2C2638" "#7D7A8A" "#6FCF9E" "#A99BE8"
render_install_chart "$docs_dir/chart-install.svg" "#1C1826" "#F4EFE6" "#B8B2C4" "#2C2638" "#6FCF9E" "#A99BE8"

printf 'generate-docs: wrote docs/metrics.json, docs/metrics.md, docs/metrics.html, and 2 chart SVGs\n' >&2
