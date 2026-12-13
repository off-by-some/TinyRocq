# Dockerized Coq compiler

`./coq` behaves like `coqc`, but runs Coq 8.20.1 in Docker. The current
directory is mounted at the same absolute path inside the container, so normal
relative paths, absolute project paths, `-Q`, and `-R` arguments continue to
work. Generated `.vo`, `.glob`, and auxiliary files are owned by the host user.

The image also includes:

- Mathematical Components, including Analysis and finmap
- Coquelicot and Flocq
- Equations
- stdpp and ExtLib
- QuickChick

## Usage

Docker must be installed and its daemon must be running. Then compile a file
from the project directory:

```sh
./coq Example.v
./coq -Q theories MyProject theories/Main.v
./coq --version
```

The first command builds the image; later commands reuse it. Changing the
Dockerfile automatically selects and builds a fresh image.

To pre-build (or refresh) the image without compiling anything, run the build
step on its own:

```sh
./build
```

`./coq` calls this same script before every run, so there's no need to run it
manually unless you want to warm the image ahead of time (e.g. in CI).

Run the included integration check with:

```sh
./coq tests/smoke.v
```

The compiler runs without network access. Only the current directory is
writable from the container; `/tmp` is ephemeral.

## Configuration

- `COQ_DOCKER_BUILD=always` rebuilds and refreshes the base image.
- `COQ_DOCKER_BUILD=never` disables automatic local builds.
- `COQ_DOCKER_IMAGE=repository/image:tag` runs a prebuilt replacement image;
  it must use `coqc` as its entrypoint. This also skips the local build.

For multi-file projects, use the wrapper anywhere a build command expects
`coqc`, for example `COQC="$PWD/coq" make`.
