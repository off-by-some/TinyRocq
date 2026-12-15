#!/usr/bin/env bash
#
# Quick ad hoc `coqc` via Docker, using whichever tinyrocq image `./build`
# has already produced (default: tinyrocq:latest, the SDK scratch image).
# Override with COQ_DOCKER_IMAGE=tinyrocq:8.20.1-core (or any other tag)
# for a different profile/runtime.

set -Eeuo pipefail

readonly host_workdir="$(pwd -P)"

if [[ "$host_workdir" == "/" ]]; then
    printf 'coq: refusing to mount the filesystem root; run from a project directory.\n' >&2
    exit 64
fi

if ! command -v docker >/dev/null 2>&1; then
    printf 'coq: Docker is required but was not found in PATH.\n' >&2
    exit 127
fi
if ! docker info >/dev/null 2>&1; then
    printf 'coq: Docker is installed, but its daemon is not available.\n' >&2
    exit 125
fi

readonly image="${COQ_DOCKER_IMAGE:-tinyrocq:latest}"

if ! docker image inspect "$image" >/dev/null 2>&1; then
    printf 'coq: image %s not found locally. Build it first, e.g.:\n' "$image" >&2
    printf '  ./build --profile sdk --runtime scratch\n' >&2
    exit 1
fi

docker_args=(
    run
    --rm
    --init
    --network none
    --read-only
    --cap-drop ALL
    --security-opt no-new-privileges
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
