# Build environment for cross-compiling ewfacquire (libewf) for Windows.
#
# Targets: Windows x86 (i686), Windows x64 (x86_64), Windows ARM64 (aarch64).
# Toolchain: llvm-mingw (clang-based mingw-w64, UCRT runtime), which provides
# all three Windows targets from a single Linux toolchain.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        autoconf \
        automake \
        autopoint \
        bison \
        ca-certificates \
        curl \
        file \
        flex \
        gettext \
        git \
        libtool \
        libtool-bin \
        make \
        pkg-config \
        xz-utils \
    && rm -rf /var/lib/apt/lists/*

# llvm-mingw multi-target toolchain (Linux x86_64 host).
ARG LLVM_MINGW_VERSION=20261215
RUN mkdir -p /opt && cd /opt \
    && curl -fsSL -o llvm-mingw.tar.xz \
        "https://github.com/mstorsjo/llvm-mingw/releases/download/${LLVM_MINGW_VERSION}/llvm-mingw-${LLVM_MINGW_VERSION}-ucrt-ubuntu-22.04-x86_64.tar.xz" \
    && tar xJf llvm-mingw.tar.xz \
    && mv "llvm-mingw-${LLVM_MINGW_VERSION}-ucrt-ubuntu-22.04-x86_64" llvm-mingw \
    && rm llvm-mingw.tar.xz

ENV PATH=/opt/llvm-mingw/bin:$PATH

COPY build.sh /usr/local/bin/build.sh
RUN chmod +x /usr/local/bin/build.sh

WORKDIR /work
CMD ["/usr/local/bin/build.sh"]