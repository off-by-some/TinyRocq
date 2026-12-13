# Dockerized Coq compiler

`./coq` behaves like `coqc`, but runs Coq 8.20.1 in Docker. The current
directory is mounted at the same absolute path inside the container, so normal
relative paths, absolute project paths, `-Q`, and `-R` arguments continue to
work. Generated `.vo`, `.glob`, and auxiliary files are owned by the host user.

The image also includes a broad set of Coq libraries and proof automation
(Mathematical Components and friends, Coquelicot, Flocq, Equations, stdpp,
ExtLib, QuickChick, hammer-tactics, interval, and more) - see `Dockerfile`
for the exact opam package list, or `dist/*/README.txt` inside a portable
export (below) for the live list with versions, generated from the opam
switch itself rather than hand-maintained here.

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
├── coq-8.20.1-linux-x86_64.tar.zst
└── coq-8.20.1-linux-x86_64.tar.zst.sha256
```

On another Linux x86_64 machine, with no Docker, opam, sudo, installation
step, or network access:

```sh
zstd -dc coq-8.20.1-linux-x86_64.tar.zst | tar -xf -
cd coq-8.20.1-linux-x86_64

./coq --version
./coq /path/to/proof.v

./coqtop            # interactive REPL
```

(A `zstd`/`unzstd` binary - or a `tar` built with zstd support, letting you
use `tar --zstd -xf ...` instead - needs to be on the target's `PATH` to
extract it; everything *inside* the archive is still fully self-contained.)

The directory is relocatable - move or copy it anywhere and `./coq`/`./coqtop` keep
working. It bundles the OCaml toolchain, findlib, Coq, and every library
listed above (QuickChick included).

Two caveats, both inherent to what's bundled rather than to this packaging:

- The target needs glibc at least as new as whatever version the bundle's
  binaries actually require - derived at packaging time from their
  versioned symbols, not assumed, and stated precisely in the bundle's own
  `README.txt`.
- QuickChick's extraction-and-run feature compiles and executes generated
  OCaml/C code at proof-check time, so it additionally needs a C toolchain
  (`cc`/`gcc`, `ld`, `as`) on the target's `PATH`. This matches a documented
  limitation of upstream Coq Platform's own prebuilt binaries.

To verify a bundle actually works - importing every bundled library,
running tactics from dynamically loaded plugins, QuickChick, Extraction,
and a multi-file project - run:

```sh
./scripts/test-portable.sh dist/coq-8.20.1-linux-x86_64.tar.zst
```

It only ever execs the bundle's own `./coq` (no opam, no Docker), so it
checks the same thing a user on a bare target machine would get. It also
accepts an already-extracted bundle directory, and defaults to the single
tarball under `dist/` if you omit the argument.
