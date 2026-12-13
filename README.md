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

## Portable (no-Docker) export

`./build --portable` exports the opam switch baked into the image as a
self-contained, offline tarball:

```sh
./build --portable
```

This produces:

```
dist/
├── coq-8.20.1-linux-x86_64.tar.gz
└── coq-8.20.1-linux-x86_64.tar.gz.sha256
```

On another Linux x86_64 machine, with no Docker, opam, sudo, installation
step, or network access:

```sh
tar -xzf coq-8.20.1-linux-x86_64.tar.gz
cd coq-8.20.1-linux-x86_64

./coq --version
./coq /path/to/proof.v
```

The directory is relocatable - move or copy it anywhere and `./coq` keeps
working. It bundles the OCaml toolchain, findlib, Coq, and every library
listed above (QuickChick included).

Two caveats, both inherent to what's bundled rather than to this packaging:

- The target needs a glibc-based Linux roughly as recent as Debian 12
  (glibc >= 2.36), matching the toolchain image.
- QuickChick's extraction-and-run feature compiles and executes generated
  OCaml/C code at proof-check time, so it additionally needs a C toolchain
  (`cc`/`gcc`, `ld`, `as`) on the target's `PATH`. This matches a documented
  limitation of upstream Coq Platform's own prebuilt binaries.

To verify a bundle actually works - importing every bundled library,
running tactics from dynamically loaded plugins, QuickChick, Extraction,
and a multi-file project - run:

```sh
./scripts/test-portable.sh dist/coq-8.20.1-linux-x86_64.tar.gz
```

It only ever execs the bundle's own `./coq` (no opam, no Docker), so it
checks the same thing a user on a bare target machine would get. It also
accepts an already-extracted bundle directory, and defaults to the single
tarball under `dist/` if you omit the argument.
