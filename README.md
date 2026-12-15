# tinyrocq

<div align="center">

<img src="assets/banner.svg" alt="tinyrocq">


<a href="https://hub.docker.com/r/cassidybridges/tinyrocq"><img src="https://img.shields.io/docker/v/cassidybridges/tinyrocq?sort=semver&label=version&labelColor=514568&color=A99BE8" alt="Docker version"></a>
<a href="https://hub.docker.com/r/cassidybridges/tinyrocq"><img src="https://img.shields.io/docker/image-size/cassidybridges/tinyrocq/latest?labelColor=514568&color=6FCF9E" alt="Docker image size"></a>
<a href="https://hub.docker.com/r/cassidybridges/tinyrocq"><img src="https://img.shields.io/docker/pulls/cassidybridges/tinyrocq?labelColor=514568&color=F4C77B" alt="Docker pulls"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-fdabb0?labelColor=514568" alt="License"></a>


**tinyrocq** is a lightweight distribution of the Coq 8.20 proof assistant, packaged for Docker and native Linux environments. It provides both a minimal Coq installation and an extended SDK with a curated collection of libraries for formal mathematics and software verification, without the overhead of a full build environment.

</div>

<br>

## Quick start

Prebuilt images are available on [Docker Hub](https://hub.docker.com/r/cassidybridges/tinyrocq) in two profiles:

```sh
# Core — Coq, including coqc, coqtop, and the standard library.
docker pull cassidybridges/tinyrocq:8.20.1-core

# SDK — Core with additional libraries for formal mathematics and verification.
docker pull cassidybridges/tinyrocq:8.20.1-sdk
```

#### Compiling a proof

Create a file named `sum.v` in your working directory:

```coq
Require Import Lia.

Theorem sum_comm n m : n + m = m + n.
Proof. lia. Qed.
```

Compile it using tinyrocq:

```sh
docker run --rm -v "$PWD:/work" -w /work \
    --user "$(id -u):$(id -g)" \
    cassidybridges/tinyrocq:8.20.1-core sum.v
```

This produces a compiled `sum.vo` file in your working directory. For alternative configurations, see the [available images](#available-images). Both profiles are also available as [portable Linux archives](#using-portable-archives) for use outside Docker.

#### Interactive sessions

To start an interactive Coq session:

```sh
docker run --rm -it -v "$PWD:/work" -w /work \
    --user "$(id -u):$(id -g)" \
    --entrypoint /opt/tinyrocq/coqtop \
    cassidybridges/tinyrocq:8.20.1-core
```

Both `coqc` and `coqtop` accept their usual command-line arguments, including `-Q` and `-R`, using paths accessible within the container.

To use the additional SDK libraries, substitute `8.20.1-sdk` for `8.20.1-core` in either command.

For alternative configurations, see the [available images](#available-images). Both profiles can also be built as [portable Linux archives](#using-portable-archives) for use outside Docker.

<br>

## Small footprint. Sound foundations.

A typical Coq Docker image can weigh several gigabytes. Much of that footprint comes from the machinery used to build it: the opam toolchain, compiler internals, redundant bytecode binaries, and build tools that many workflows never need.

tinyrocq separates what is needed to build Coq from what is needed to use it, retaining the runtime dependencies of `coqc`, `coqtop`, and their libraries.

<div align="center">
  <img src="docs/chart-sizes.svg" alt="Docker image size, grouped by profile: coqorg/coq:8.20.1 upstream at 5.90 GB; tinyrocq:core at 885 MB and tinyrocq:core-debian at 980 MB; tinyrocq:sdk at 1.45 GB and tinyrocq:sdk-debian at 1.80 GB" width="100%">
</div>

The `core` image provides the same package selection as upstream, reducing its image size by a factor of <!-- CORE_RATIO -->6.8x<!-- /CORE_RATIO -->. Even `sdk`, with <!-- PKG_DIFF -->55<!-- /PKG_DIFF --> additional packages, achieves a reduction by a factor of <!-- SDK_RATIO -->4.1x<!-- /SDK_RATIO -->.

Both profiles are also available as compressed, self-contained Linux bundles. No rebuilding the toolchain, no local opam installation, and no container runtime required.

<div align="center">
  <img src="docs/chart-install.svg" alt="Install size by packaging stage: core goes from a 2.56 GB plain opam install, to 669 MB packaged by tinyrocq, to a 147 MB portable archive; sdk goes from 3.23 GB, to 1.08 GB, to 281 MB" width="100%">
</div>

Less to download, less to store, less time spent setting things up, and more time spent doing mathematics.

You're... welcome?

<br>


## Available images

Each profile is available in two runtime variants: a minimal `scratch` image with BusyBox, or a `debian:bookworm-slim` image with a conventional Linux userspace.

All images are published under [`cassidybridges/tinyrocq`](https://hub.docker.com/r/cassidybridges/tinyrocq).

<table width="100%">
  <thead>
    <tr>
      <th width="30%" align="left">Tag</th>
      <th width="15%" align="left">Base</th>
      <th width="55%" align="left">Contents</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><code>8.20.1-core</code></td>
      <td>Scratch</td>
      <td>Coq and its standard library</td>
    </tr>
    <tr>
      <td><code>8.20.1-sdk</code></td>
      <td>Scratch</td>
      <td>Core and the SDK libraries</td>
    </tr>
    <tr>
      <td><code>8.20.1-core-debian</code></td>
      <td>Debian</td>
      <td>Core with a Debian userspace</td>
    </tr>
    <tr>
      <td><code>8.20.1-sdk-debian</code></td>
      <td>Debian</td>
      <td>SDK with a Debian userspace and C toolchain</td>
    </tr>
  </tbody>
</table>

The `latest` and `8.20.1` tags both point at `8.20.1-sdk`.

The scratch variants are intended for lightweight proof execution, while the Debian variants provide a more extensible runtime environment. QuickChick's native extraction-and-run feature requires the C toolchain provided by `sdk-debian`.


### SDK libraries

The SDK extends the core distribution with a curated collection of libraries covering abstract algebra, mathematical analysis, numerical reasoning, information theory, relational algebra, proof automation, and property-based testing.

The following package inventory is generated directly from the resolved SDK opam switch:

<!-- BEGIN SDK PACKAGES -->
| Package | Version | Description | Documentation |
| --- | --- | --- | --- |
| `coq-aac-tactics` | `8.20.0` | Coq tactics for rewriting universally quantified equations, modulo associative (and possibly commutative and idempotent) operators | [Homepage](https://github.com/coq-community/aac-tactics) |
| `coq-bignums` | `9.0.0+coq8.20` | Bignums, the Coq library of arbitrarily large numbers | [Homepage](https://github.com/coq-community/bignums) |
| `coq-coquelicot` | `3.4.5` | A Coq formalization of real analysis compatible with the standard library | [Homepage](http://coquelicot.saclay.inria.fr/) |
| `coq-elpi` | `2.4.0` | Elpi extension language for Coq | [Homepage](https://github.com/LPCIC/coq-elpi) |
| `coq-equations` | `1.3.1+8.20` | A function definition package for Coq | [Homepage](https://mattam82.github.io/Coq-Equations) |
| `coq-ext-lib` | `0.13.2` | A library of Coq definitions, theorems, and tactics | [Documentation](https://coq-community.github.io/coq-ext-lib/) |
| `coq-flocq` | `4.2.2` | A formalization of floating-point arithmetic for the Coq system | [Homepage](https://flocq.gitlabpages.inria.fr/) |
| `coq-hammer-tactics` | `1.3.2+8.20` | Reconstruction tactics for the hammer for Coq | [Homepage](https://github.com/lukaszcz/coqhammer) |
| `coq-infotheo` | `0.9.6` | Discrete probabilities and information theory for Rocq | [Homepage](https://github.com/affeldt-aist/infotheo) |
| `coq-interval` | `4.11.5` | A Coq tactic for proving bounds on real-valued expressions automatically | [Homepage](https://coqinterval.gitlabpages.inria.fr/) |
| `coq-itauto` | `8.20.0` | Reflexive SAT solver with Nelson-Oppen support, parameterised by a leaf tactic inside Coq | [Homepage](https://gitlab.inria.fr/fbesson/itauto) |
| `coq-mathcomp-algebra-tactics` | `1.2.7` | Ring, field, lra, nra, and psatz tactics for Mathematical Components | [Homepage](https://github.com/math-comp/algebra-tactics) |
| `coq-mathcomp-analysis` | `1.14.0` | An analysis library for mathematical components | [Homepage](https://github.com/math-comp/analysis) |
| `coq-mathcomp-bigenough` | `1.0.3` | A small library to do epsilon - N reasoning | [Homepage](https://github.com/math-comp/bigenough) |
| `coq-mathcomp-classical` | `1.14.0` | A library for classical logic for mathematical components | [Homepage](https://github.com/math-comp/analysis) |
| `coq-mathcomp-multinomials` | `2.4.0` | A Multivariate polynomial Library for the Mathematical Components Library | [Homepage](https://github.com/math-comp/multinomials) |
| `coq-mathcomp-reals` | `1.14.0` | A library for real numbers for mathematical components | [Homepage](https://github.com/math-comp/analysis) |
| `coq-mathcomp-reals-stdlib` | `1.14.0` | A library to link real numbers from mathematical components and Stdlib | [Homepage](https://github.com/math-comp/analysis) |
| `coq-mathcomp-word` | `3.5` | Yet Another Coq Library on Machine Words | [Homepage](https://github.com/jasmin-lang/coqword) |
| `coq-mathcomp-zify` | `1.6.0+2.3+8.18` | Micromega tactics for Mathematical Components | [Homepage](https://github.com/math-comp/mczify) |
| `coq-quickchick` | `2.2.0` | Randomized Property-Based Testing for Coq | [Homepage](https://github.com/QuickChick/QuickChick) |
| `coq-relation-algebra` | `1.7.11` | Relation Algebra and KAT in Coq | [Homepage](http://perso.ens-lyon.fr/damien.pous/ra/) |
| `coq-simple-io` | `1.11.0` | IO monad for Coq | [Homepage](https://github.com/Lysxia/rocq-simple-io) |
| `coq-stdpp` | `1.12.0` | An extended "Standard Library" for Coq | [Homepage](https://gitlab.mpi-sws.org/iris/stdpp) |
| `rocq-hierarchy-builder` | `1.9.1` | High level commands to declare and evolve a hierarchy based on packed classes | [Homepage](https://github.com/math-comp/hierarchy-builder) |
| `rocq-mathcomp-algebra` | `2.4.0` | Mathematical Components Library on Algebra | [Homepage](https://math-comp.github.io/) |
| `rocq-mathcomp-field` | `2.4.0` | Mathematical Components Library on Fields | [Homepage](https://math-comp.github.io/) |
| `rocq-mathcomp-fingroup` | `2.4.0` | Mathematical Components Library on finite groups | [Homepage](https://math-comp.github.io/) |
| `rocq-mathcomp-finmap` | `2.2.2` | Finite sets, finite maps, finitely supported functions | [Homepage](https://github.com/math-comp/finmap) |
| `rocq-mathcomp-solvable` | `2.4.0` | Mathematical Components Library on finite groups (II) | [Homepage](https://math-comp.github.io/) |
| `rocq-mathcomp-ssreflect` | `2.4.0` | Small Scale Reflection | [Homepage](https://math-comp.github.io/) |
<!-- END SDK PACKAGES -->

Relation Algebra is built without its optional SSReflect and AAC tactics integrations for compatibility with the SDK's dependency set. Both SSReflect and AAC tactics remain independently available.

## Building locally

Building tinyrocq requires Docker with Buildx. The `build` script supports both Docker images and self-contained, portable Linux archives.

By default, it builds both profiles (`core` and `sdk`) for both base image variants (`scratch` and `debian`).

#### Build commands

```sh
./build                     # Build all four Docker images
./build --profile core      # Build only the core images
./build --runtime scratch   # Build only the scratch images
./build --portable          # Build both portable archives
./build --all --jobs 16     # Build everything with 16 parallel jobs
```

#### Using portable archives

For use outside Docker, prebuilt Linux archives are available from the [GitHub Releases](https://github.com/off-by-some/TinyRocq/releases) page. To use them, extract the desired archive and invoke the compiler directly:

```sh
zstd -dc tinyrocq-8.20.1-sdk-linux-x86_64.tar.zst | tar -xf -
cd tinyrocq-8.20.1-sdk-linux-x86_64
./coq proof.v
```

The installation is self-contained, relocatable, and requires neither Docker nor opam. It can also be used from a read-only mount.

The host must provide a glibc version at least as recent as the one specified in the archive's `README.txt`. QuickChick's native extraction-and-run feature additionally requires a C toolchain on `PATH`.


#### Build options

| Option | Description | Default |
| --- | --- | --- |
| `--profile` | Select `core` or `sdk` | Both |
| `--runtime` | Select `scratch` or `debian` | Both |
| `--jobs`, `-j` | Number of parallel build jobs | CPU count |
| `--compression-level` | Zstandard archive compression level | `19` |
| `--portable` | Build portable archives instead of Docker images | Off |
| `--all` | Build both Docker images and portable archives | Off |

Options can be combined to select the desired build configuration.

<br>


## License

tinyrocq's packaging infrastructure is licensed under the [MIT License](LICENSE). Bundled software retains its respective upstream licenses.

Each distribution includes a `MANIFEST.txt` recording its bundled packages and versions, and a `THIRD-PARTY-LICENSES.txt` documenting their declared licenses. Both are generated directly from the resolved opam switch.

See [NOTICE](NOTICE) for additional attribution.

<br>

---

<div align="center">

  <strong>small tools. solid proofs.</strong>

  <sub>
    <a href="https://hub.docker.com/r/cassidybridges/tinyrocq">Docker Hub</a>
    ·
    <a href="../../releases">Releases</a>
    ·
    <a href="../../issues">Issues</a>
    ·
    <a href="LICENSE">MIT License</a>
  </sub>

</div>
