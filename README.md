# TinyRocq

<div align="center">

<img src="assets/banner.svg" alt="TinyRocq">


<a href="https://hub.docker.com/r/cassidybridges/tinyrocq"><img src="https://img.shields.io/docker/v/cassidybridges/tinyrocq?sort=semver&label=version" alt="Docker version"></a>
<a href="https://hub.docker.com/r/cassidybridges/tinyrocq"><img src="https://img.shields.io/docker/image-size/cassidybridges/tinyrocq/latest" alt="Docker image size"></a>
<a href="https://hub.docker.com/r/cassidybridges/tinyrocq"><img src="https://img.shields.io/docker/pulls/cassidybridges/tinyrocq" alt="Docker pulls"></a>


TinyRocq packages the Coq 8.20 proof assistant along with a curated collection of libraries into lightweight Docker images and allows you to build self-contained, relocatable Linux archives.

</div>

<br>

## Quick Start

Prebuilt images are available on [Docker Hub](https://hub.docker.com/r/cassidybridges/tinyrocq) in two profiles:

```sh
# a minimal Coq installation, including `coqc`, `coqtop`, and the standard library.
docker pull cassidybridges/tinyrocq:8.20.1-core

# extends `core` with a collection of preinstalled libraries for formal verification.
docker pull cassidybridges/tinyrocq:8.20.1-sdk
```

If you'd like to check out the [other available images](#available-images), or you'd prefer to run Coq outside of Docker, both profiles can also be built as [portable Linux archives](#portable-archives).



## Running with Docker


To compile a Coq file or start an interactive session:

```sh
docker run --rm -v "$PWD:/work" -w /work --user "$(id -u):$(id -g)" \
  cassidybridges/tinyrocq:8.20.1-core Example.v

docker run --rm -it -v "$PWD:/work" -w /work --user "$(id -u):$(id -g)" \
  --entrypoint /opt/tinyrocq/coqtop cassidybridges/tinyrocq:8.20.1-core
```

Command-line arguments, including `-Q` and `-R`, work as they would with a local installation of `coqc` and `coqtop`, using paths accessible within the container.

For example, Compiling a given file `sum.v`:

```coq
Require Import Lia.

Theorem sum_comm n m : n + m = m + n.
Proof. lia. Qed.
```

produces a `sum.vo` file in your working directory.


<br>

## Small footprint. Sound foundations.

A typical Coq Docker image can weigh several gigabytes. Much of that footprint comes from the machinery used to build it: the opam toolchain, compiler internals, redundant bytecode binaries, and build tools that many workflows never need.

TinyRocq separates what is needed to build Coq from what is needed to use it, retaining the runtime dependencies of `coqc`, `coqtop`, and their libraries.

<div align="center">
  <img src="docs/chart-sizes.svg" alt="Docker image size, grouped by profile: coqorg/coq:8.20.1 upstream at 5.90 GB; tinyrocq:core at 885 MB and tinyrocq:core-debian at 980 MB; tinyrocq:sdk at 1.44 GB and tinyrocq:sdk-debian at 1.79 GB" width="100%">
</div>

The `core` image provides the same package selection as upstream at roughly one-seventh of its size. Even the `sdk` image, with 55 additional packages, weighs in at less than a quarter of the original.

Both profiles are also available as self-contained, compressed portable archives. No rebuilding the toolchain, no local opam installation, and no container runtime required.

<div align="center">
  <img src="docs/chart-install.svg" alt="Install size by packaging stage: core goes from a 2.56 GB plain opam install, to 669 MB packaged by TinyRocq, to a 147 MB portable archive; sdk goes from 3.21 GB, to 1.08 GB, to 276 MB" width="100%">
</div>

Less to download, less to store, and less time spent setting things up. More time spent doing mathematics.

You're... welcome?

<br>


## Portable archives

Both the `core` and `sdk` profiles can also be built as portable, self-contained archives:

```sh
./build --portable
```

Once built, extract the desired archive and invoke the compiler directly:

```sh
zstd -dc tinyrocq-8.20.1-sdk-linux-x86_64.tar.zst | tar -xf -
cd tinyrocq-8.20.1-sdk-linux-x86_64
./coq proof.v
```

The installation is relocatable, including onto a read-only mount. Each archive includes a `MANIFEST.txt` listing every bundled package and version, and a `THIRD-PARTY-LICENSES.txt` recording their declared licenses. Both are generated directly from the opam switch.

The host must provide a glibc version at least as recent as the one specified in the bundle's `README.txt`. The `sdk` profile and QuickChick require a C toolchain on `PATH`.

<br>

## Building locally

Building TinyRocq locally requires Docker with Buildx.

The `build` script can be used to build Docker images, portable archives, or both. By default, it builds both profiles (`core` and `sdk`) for both base image variants (`scratch` and `debian`).

```sh
./build                     # Build all four Docker images
./build --profile core      # Build only the core images
./build --runtime scratch   # Build only the scratch images
./build --portable          # Build both portable archives
./build --all --jobs 16     # Build everything with 16 parallel jobs
```

### Build options

| Option | Description | Default |
| --- | --- | --- |
| `--profile` | Select `core` or `sdk` | Both |
| `--runtime` | Select `scratch` or `debian` | Both |
| `--jobs`, `-j` | Number of parallel build jobs | CPU count |
| `--compression-level` | Zstandard compression level | `19` |
| `--portable` | Build portable archives instead of Docker images | Off |
| `--all` | Build Docker images and portable archives | Off |

Options can be combined to select the desired build configuration.



## Available images

Both profiles can be built using either `scratch` or `debian:bookworm-slim` as their base image.

| Local image tag | Docker Hub tag | Base | Contents |
| --- | --- | --- | --- |
| `tinyrocq:core` | `cassidybridges/tinyrocq:8.20.1-core` | `scratch` | Upstream Coq and its standard library |
| `tinyrocq:sdk` | `cassidybridges/tinyrocq:8.20.1-sdk` | `scratch` | Core, plus the full library set (Mathematical Components, Coquelicot, Flocq, Equations, stdpp, QuickChick, hammer-tactics, and more) |
| `tinyrocq:core-debian` | `cassidybridges/tinyrocq:8.20.1-core-debian` | `debian:bookworm-slim` | Core, with a Debian userspace |
| `tinyrocq:sdk-debian` | `cassidybridges/tinyrocq:8.20.1-sdk-debian` | `debian:bookworm-slim` | SDK, with a Debian userspace and a C toolchain for QuickChick's native extraction-and-run feature |

`cassidybridges/tinyrocq:latest` and `cassidybridges/tinyrocq:8.20.1` both point at `sdk`.

<br>