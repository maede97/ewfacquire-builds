# ewfacquire for Windows — cross-compilation via Docker

Cross-compiles [ewfacquire](https://github.com/libyal/libewf) from the
[libyal/libewf](https://github.com/libyal/libewf) git repository for Windows
targets, from Linux, using Docker.

By default the build clones the repository and checks out the **latest
release tag**. Pin a specific revision with the `LIBEWF_REF` environment
variable (tag, branch, or commit), e.g. `LIBEWF_REF=20260924` or
`LIBEWF_REF=main`.

## Targets

| Output dir | Triplet            | Windows platform        |
|------------|--------------------|-------------------------|
| `x86/`     | `i686-w64-mingw32`   | Windows x86 (32-bit)    |
| `x86_64/`  | `x86_64-w64-mingw32` | Windows x64 (64-bit)    |
| `arm64/`   | `aarch64-w64-mingw32`| Windows on ARM (ARM64)  |

The toolchain is [llvm-mingw](https://github.com/mstorsjo/llvm-mingw)
(clang-based mingw-w64, UCRT runtime), which provides all three Windows
targets from a single Linux toolchain.

## Build

```sh
docker build -t ewfacquire-win-build .
docker run --rm \
    -e "BUILD_UID=$(id -u)" -e "BUILD_GID=$(id -g)" \
    -v "$PWD/out:/out" ewfacquire-win-build
```

Pin the source revision (optional):

```sh
docker run --rm \
    -e "BUILD_UID=$(id -u)" -e "BUILD_GID=$(id -g)" \
    -e "LIBEWF_REF=20260924" \
    -v "$PWD/out:/out" ewfacquire-win-build
```

Binaries land in `out/<arch>/` (`ewfacquire.exe` plus the other ewf tools:
`ewfacquirestream`, `ewfdebug`, `ewfexport`, `ewfinfo`, `ewfrecover`,
`ewfverify`, `ewfmount`). `out/BUILD-INFO.txt` records versions/toolchain.

## What the build does

1. Clones `libyal/libewf` from git and checks out the latest release tag
   (or `$LIBEWF_REF` if set).
2. Runs `synclibs.sh` — vendors the libyal dependencies (libcerror,
   libcthreads, libbfio, libuna, libhmac, libcaes, ...) into the source tree.
3. Runs `autogen.sh` (autoreconf).
4. Builds a static zlib 1.3.2 per target (llvm-mingw does not ship zlib;
   libewf requires it for write support — ewfacquire needs it).
5. Per target: configures with
   `--host=<triplet> --disable-nls --enable-static-executables --with-zlib=<prebuilt>`
   and builds. The tools end up as **static executables** — no libewf DLL or
   other third-party DLLs need to be shipped; only standard Windows system
   DLLs (kernel32, ucrtbase, ...) are used at runtime.
6. Strips and copies the PE binaries to `out/<arch>/`.

The image also provides `bison`/`flex` — libodraw (a libewf dependency)
regenerates its cue parser from a `.y` file during the build.

## CI (GitHub Actions)

`.github/workflows/build-windows.yml` runs the same Docker pipeline on
GitHub Actions and publishes the binaries two ways:

- **Triggers:** every push to `main`, plus manual runs
  (*Run workflow*) with an optional `libewf_ref` input (tag/branch/commit;
  empty = latest release tag).
- **Workflow artifacts:** `ewfacquire-windows-x86`, `ewfacquire-windows-x64`,
  `ewfacquire-windows-arm64` — each containing the tools for that
  architecture plus `BUILD-INFO.txt`.
- **GitHub release** (tag `ewf-<libewf-version>`, e.g. `ewf-20260924`):
  per-architecture zip archives (`ewfacquire-<version>-windows-{x86,x64,arm64}.zip`)
  with release notes containing the build info. Builds of an explicit
  `libewf_ref` get a suffixed tag (`ewf-<version>-<ref>-<commit>`) and are
  marked as pre-releases. Rebuilding replaces the previous release.

## Notes

- **Windows ARM64**: the `arm64/` binaries run on Windows 10/11 on ARM
  (e.g. Snapdragon laptops). UCRT is part of the OS on those versions.
- **Windows version requirement**: the binaries link against the UCRT
  (`ucrtbase.dll`), so they require Windows 10 or later (Windows 7/8.1
  do not ship UCRT).
- **Windows x86**: 32-bit binaries run on both 32-bit and 64-bit Windows.
- OpenSSL is not used: libhmac/libcaes fall back to their built-in MD5/SHA/AES
  implementations, so all ewfacquire digest options (md5, sha1, sha256) work.
- On Windows, ewfacquire acquires from raw (dd) image files and physical
  drives (`\\.\PHYSICALDRIVE<n>`); device auto-detection metadata works via
  the Windows APIs. See `ewfacquire -h` / the manual for details.

## Rebuild from scratch

```sh
docker build --no-cache -t ewfacquire-win-build .
```