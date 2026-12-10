FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates xz-utils cmake ninja-build python3 git patch clang lld make file \
  && rm -rf /var/lib/apt/lists/*
