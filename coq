#!/usr/bin/env bash

set -Eeuo pipefail

readonly script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly host_workdir="$(pwd -P)"

if [[ "$host_workdir" == "/" ]]; then
    printf 'coq: refusing to mount the filesystem root; run from a project directory.\n' >&2
    exit 64
fi

image="$("$script_dir/build")"

docker_args=(
    run
    --rm
    --init
    --network none
    --user "$(id -u):$(id -g)"
    --env HOME=/tmp
    --tmpfs /tmp:rw,exec,nosuid,size=512m
    --volume "${host_workdir}:${host_workdir}:rw"
    --workdir "$host_workdir"
)

# Match normal CLI behavior: keep stdin attached and allocate a TTY only when
# both ends are terminals. This works for interactive diagnostics and CI pipes.
if [[ -t 0 && -t 1 ]]; then
    docker_args+=(--interactive --tty)
else
    docker_args+=(--interactive)
fi

exec docker "${docker_args[@]}" "$image" "$@"
