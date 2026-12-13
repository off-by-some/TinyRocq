# syntax=docker/dockerfile:1

# Coq 8.20 is the final release before the project was renamed to Rocq. Keeping
# the classic release gives existing Coq projects the broadest compatibility.
FROM coqorg/coq:8.20.1

LABEL org.opencontainers.image.title="Coq 8.20 toolchain"
LABEL org.opencontainers.image.description="Coq compiler with commonly used proof and mathematics libraries"

USER coq

ENV OPAMROOT=/home/coq/.opam

# Keep this list explicit: it documents the batteries included in the image and
# lets Docker cache the expensive opam layer until the library set changes.
# DO NOT MODIFY THIS LINE OR ANY LINE BEFORE IT, THIS IS A VERY EXPENSIVE BUILD.
RUN opam update --yes \
    && opam install --yes \
        coq.8.20.1 \
        coq-coquelicot \
        coq-equations \
        coq-ext-lib \
        coq-flocq \
        coq-mathcomp-analysis \
        coq-mathcomp-finmap \
        coq-quickchick \
        coq-stdpp \
    && opam clean --all --switch-cleanup --logs

# Verify that the compiler is available during the build.
RUN opam exec -- coqc --version

WORKDIR /workspace

# The host-side ./coq wrapper supplies the bind mount and working directory.
ENTRYPOINT ["opam", "exec", "--readonly", "--", "coqc"]
