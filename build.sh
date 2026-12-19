#!/bin/bash
#
# Cross-compiles ewfacquire (and the other ewf tools) from libewf for
# Windows targets using the llvm-mingw toolchain:
#
#   i686-w64-mingw32      -> Windows x86    (32-bit)
#   x86_64-w64-mingw32    -> Windows x64    (64-bit)
#   aarch64-w64-mingw32   -> Windows ARM64
#
# The tools are built as static executables (no libewf DLL needed at runtime).
# Artifacts are written to $OUT_DIR/<arch>/ewfacquire.exe etc.
set -euo pipefail

LIBEWF_REPO="https://github.com/libyal/libewf.git"
LIBEWF_REF="${LIBEWF_REF:-}"
SRC_NAME="libewf"
SRC_DIR="/work/${SRC_NAME}"
TOOLCHAIN="/opt/llvm-mingw"
ZLIB_VERSION="1.3.2"
ZLIB_URL="https://github.com/madler/zlib/archive/refs/tags/v${ZLIB_VERSION}.tar.gz"
OUT_DIR="${OUT_DIR:-/out}"

TRIPLETS="i686-w64-mingw32 x86_64-w64-mingw32 aarch64-w64-mingw32"
TOOLS="ewfacquire ewfacquirestream ewfdebug ewfexport ewfinfo ewfrecover ewfverify ewfmount"

export LC_ALL=C
BASE_PATH="${PATH}"
export PATH="${TOOLCHAIN}/bin:${BASE_PATH}"
JOBS="$(nproc)"

log() { printf '\n=== %s ===\n' "$*"; }

# --------------------------------------------------------------------------
# 1. Source tree: clone from git, vendor libyal dependencies, generate build
#    system.
#    LIBEWF_REF (env) selects a tag/branch/commit; default: latest tag.
# --------------------------------------------------------------------------
log "Cloning ${LIBEWF_REPO}"
rm -rf "${SRC_DIR}"
git clone "${LIBEWF_REPO}" "${SRC_DIR}"
cd "${SRC_DIR}"

if [ -n "${LIBEWF_REF}" ]; then
    log "Checking out LIBEWF_REF=${LIBEWF_REF}"
    git checkout --quiet "${LIBEWF_REF}"
else
    LIBEWF_REF="$(git tag --sort=-v:refname | head -n 1)"
    log "Checking out latest tag: ${LIBEWF_REF}"
    git checkout --quiet "${LIBEWF_REF}"
fi
LIBEWF_COMMIT="$(git rev-parse HEAD)"

log "Vendoring libyal dependencies (synclibs.sh)"
./synclibs.sh

log "Generating build system (autogen.sh)"
./autogen.sh

# --------------------------------------------------------------------------
# 2. Pre-build a static zlib per target.
#    libewf requires zlib for write support (ewfacquire is useless without
#    it) and llvm-mingw does not ship zlib.
# --------------------------------------------------------------------------
log "Fetching zlib ${ZLIB_VERSION}"
cd /work
if [ ! -f "zlib-${ZLIB_VERSION}.tar.gz" ]; then
    curl -fsSL -o "zlib-${ZLIB_VERSION}.tar.gz" "${ZLIB_URL}"
fi
rm -rf "zlib-${ZLIB_VERSION}"
tar xzf "zlib-${ZLIB_VERSION}.tar.gz"

for TRIPLET in ${TRIPLETS}; do
    log "Building static zlib for ${TRIPLET}"
    rm -rf "zlib-build-${TRIPLET}"
    cp -a "zlib-${ZLIB_VERSION}" "zlib-build-${TRIPLET}"
    make -C "zlib-build-${TRIPLET}" -f win32/Makefile.gcc libz.a \
        CC="${TRIPLET}-gcc" AR="${TRIPLET}-ar" RANLIB="${TRIPLET}-ranlib"

    rm -rf "/work/zlib-${TRIPLET}"
    mkdir -p "/work/zlib-${TRIPLET}/include" "/work/zlib-${TRIPLET}/lib"
    cp "zlib-${ZLIB_VERSION}/zlib.h" "zlib-${ZLIB_VERSION}/zconf.h" \
        "/work/zlib-${TRIPLET}/include/"
    cp "zlib-build-${TRIPLET}/libz.a" "/work/zlib-${TRIPLET}/lib/"
done

# --------------------------------------------------------------------------
# 3. Configure and build libewf per target.
# --------------------------------------------------------------------------
for TRIPLET in ${TRIPLETS}; do
    case "${TRIPLET}" in
        i686-w64-mingw32)     ARCH="x86";    EXPECT_ARCH="Intel 80386\|Intel i386" ;;
        x86_64-w64-mingw32)   ARCH="x86_64"; EXPECT_ARCH="x86-64" ;;
        aarch64-w64-mingw32)  ARCH="arm64";  EXPECT_ARCH="Aarch64\|ARM64" ;;
        *) echo "Unknown triplet: ${TRIPLET}" >&2; exit 1 ;;
    esac

    log "Configuring libewf for ${TRIPLET} (Windows ${ARCH})"

    BUILD_DIR="/work/build-${TRIPLET}"
    rm -rf "${BUILD_DIR}"
    cp -a "${SRC_DIR}" "${BUILD_DIR}"
    rm -rf "${BUILD_DIR}/.git"
    cd "${BUILD_DIR}"

    # Shim directory so tools invoked without a target prefix (windres,
    # dlltool, ...) resolve to the current target's binaries.
    SHIM="/work/shim-${TRIPLET}"
    rm -rf "${SHIM}"
    mkdir -p "${SHIM}"
    for tool in windres dlltool ar ranlib strip nm objdump objcopy as ld gcc g++; do
        if [ -x "${TOOLCHAIN}/bin/${TRIPLET}-${tool}" ]; then
            ln -s "${TOOLCHAIN}/bin/${TRIPLET}-${tool}" "${SHIM}/${tool}"
        fi
    done
    export PATH="${SHIM}:${TOOLCHAIN}/bin:${BASE_PATH}"

    ./configure \
        --host="${TRIPLET}" \
        --prefix=/usr/local \
        --disable-nls \
        --enable-static-executables \
        --with-zlib="/work/zlib-${TRIPLET}" \
        CC="${TRIPLET}-gcc" \
        CXX="${TRIPLET}-g++" \
        CFLAGS="-O2"

    log "Building libewf for ${TRIPLET} (-j${JOBS})"
    make -j"${JOBS}"

    # ------------------------------------------------------------ collect --
    log "Collecting Windows ${ARCH} binaries"
    DEST="${OUT_DIR}/${ARCH}"
    mkdir -p "${DEST}"

    for prog in ${TOOLS}; do
        # On Windows targets automake appends $(EXEEXT), so the linked
        # binary is ewftools/<prog>.exe.
        binary=""
        for candidate in "ewftools/${prog}.exe" "ewftools/${prog}"; do
            if [ -f "${candidate}" ]; then
                binary="${candidate}"
                break
            fi
        done
        if [ -z "${binary}" ]; then
            continue
        fi
        if ! file "${binary}" | grep -q "PE32"; then
            echo "WARNING: ${binary} is not a PE executable, skipping" >&2
            continue
        fi
        if ! file "${binary}" | grep -q "${EXPECT_ARCH}"; then
            echo "WARNING: ${binary} architecture mismatch, got: $(file "${binary}")" >&2
        fi
        "${TRIPLET}-strip" -o "${binary}" "${binary}" 2>/dev/null || true
        cp "${binary}" "${DEST}/${prog}.exe"
        echo "  ${DEST}/${prog}.exe"
    done
done

# --------------------------------------------------------------------------
# 4. Record build provenance.
# --------------------------------------------------------------------------
{
    echo "libewf version:      $(grep -m1 'AC_INIT' -A2 "${SRC_DIR}/configure.ac" | grep -oE '\[2[0-9]+\]' | tr -d '[]')"
    echo "libewf ref:          ${LIBEWF_REF} (${LIBEWF_COMMIT})"
    echo "toolchain:           llvm-mingw (UCRT, $(ls -d /opt/llvm-mingw 2>/dev/null >/dev/null && echo multi-target i686/x86_64/aarch64))"
    echo "clang version:       $(clang --version | head -n1)"
    echo "built on:            $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "targets:             x86 (i686), x86_64, arm64 (aarch64)"
} > "${OUT_DIR}/BUILD-INFO.txt"

log "Done. Artifacts in ${OUT_DIR}"

# When running as root (default), hand the artifacts back to the invoking
# user so they are not root-owned on the host.
if [ "$(id -u)" -eq 0 ]; then
    chown -R "${BUILD_UID:-0}:${BUILD_GID:-0}" "${OUT_DIR}" 2>/dev/null || true
fi

ls -laR "${OUT_DIR}" | head -40