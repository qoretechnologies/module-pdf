# PDFium dependency package

This directory maintains the separate `qore-pdfium` source package required by
the Debian/Ubuntu PDF module. All upstream revisions and source exclusions are
in `upstream.json`; the native library and GN build tool are built from source.
No network access is needed during `dpkg-buildpackage` or Launchpad builds.

Prepare a source tree and its original tarball (network access is needed only
when the source cache is empty):

```sh
python3 packaging/pdfium/repack.py --cache /path/to/pdfium-cache --output /path/to/output
cd /path/to/output/qore-pdfium-148.0.7778+ds
dpkg-buildpackage -S -us -uc
dpkg-buildpackage -b -us -uc
```

An existing verified upstream checkout with all dependency repositories can be
used with `--sources /path/to/pdfium` instead of `--cache`. The output directory
must be empty or absent. Its original archive is reproducible: file order,
ownership and timestamps are fixed; every source commit is verified.

See `debian/README.source` for feature scope, ABI naming, qualification limits
and security update responsibilities. Keep this recipe and the PPA source
package together when updating the dependency. The Qore module package and
this dependency have independent source and binary versions.

Debian 13 builds use ICU 76 and the Clang 21 toolchain from the official
`trixie-backports` archive. The recipe requires `libicu-dev (>= 76)`; Ubuntu
26.04 satisfies that constraint with its newer ICU. Prepare a separate source
version with a `~deb13` revision and `trixie` changelog distribution for Debian.
Build and test natively for each distribution and architecture.

The qualified Ubuntu 26.04 binaries require glibc 2.43, ICU 78 and `libjpeg8`.
They cannot be installed on stock Debian 13, which supplies glibc 2.41, ICU 76
and `libjpeg62-turbo`. Reuse the pinned source archive and recipe, then rebuild
against Debian's libraries. See `QUALIFICATION-DEBIAN13` for the checked
amd64/arm64 candidate and retained evidence.

## macOS arm64

This recipe builds the PDFium 148 C API as `libpdfium-qore148.dylib` for
Apple Silicon. Use full Xcode with Apple clang 21, Ninja, Git and Python 3.12+
on the build host. Select Xcode with `xcode-select` or `DEVELOPER_DIR` and put
the chosen Python and Ninja on `PATH`. The GN tool is built from its pinned
source. PDFium uses its pinned FreeType and embeds ICU data in the library.

Start in the module-pdf checkout. Choose an empty output directory and a prefix
that will also be available at runtime. Preparing the tree with `--macos`
skips Debian's reproducible tarball step, which requires GNU tar options.

```sh
module_src="$PWD"
work=$(mktemp -d)
prefix="$HOME/.local/qore-pdfium-148"
python3 packaging/pdfium/repack.py --macos --cache "$work/cache" --output "$work/src"
cd "$work/src/qore-pdfium-148.0.7778+ds"
patch -p1 < "$module_src/packaging/pdfium/macos/shared-library.patch"
cat > build/config/gclient_args.gni <<'GN'
build_with_chromium = false
checkout_android = false
checkout_skia = false
GN
(cd gn-src && python3 build/gen.py --no-last-commit-position)
cat > gn-src/out/last_commit_position.h <<'GN'
#define LAST_COMMIT_POSITION_NUM 2342
#define LAST_COMMIT_POSITION "2342 (129ce6b9af1a)"
GN
ninja -C gn-src/out gn
mkdir -p out/Release
cp "$module_src/packaging/pdfium/macos/args.gn" out/Release/
gn-src/out/gn gen out/Release
ninja -C out/Release pdfium
install -d "$prefix/lib" "$prefix/include/pdfium-qore"
install -m 755 out/Release/libpdfium-qore148.dylib "$prefix/lib/"
install -m 644 public/*.h "$prefix/include/pdfium-qore/"
```

The shipped GN arguments use Xcode at `/Applications/Xcode.app`. For a
different location, set `clang_base_path` in `out/Release/args.gn` to the
selected Xcode toolchain's `usr` directory before running `gn gen`.
For an existing verified source cache, replace `--cache "$work/cache"` with
`--sources /path/to/pdfium`, including its pinned dependency checkouts.

Verify the installed C API by extracting text and checking rendered pixels,
then configure the module against the same SDK. The executable's run path
resolves the dylib in the selected prefix.

```sh
xcrun clang "$module_src/packaging/pdfium/debian/tests/api.c" \
  -I"$prefix/include/pdfium-qore" -L"$prefix/lib" -lpdfium-qore148 \
  -Wl,-rpath,"$prefix/lib" -o "$work/pdfium-api"
"$work/pdfium-api"
cmake -S "$module_src" -B "$work/module-build" -DREQUIRE_PDFIUM=ON \
  -DPDFIUM_INCLUDE_DIR="$prefix/include/pdfium-qore" \
  -DPDFIUM_LIBRARY="$prefix/lib/libpdfium-qore148.dylib"
cmake --build "$work/module-build"
```

## Fedora / RPM

The RPM recipe under `packaging/pdfium/rpm/` builds `libpdfium-qore148` and
`libpdfium-qore-devel` (providing `pkgconfig(pdfium-qore) = 148.0.7778`) from
the same pinned source archive and feature scope as the Debian package. No
network access is needed during `rpmbuild`.

Prepare the reproducible source archive (network access is needed only when
the source cache is empty), copy the recipe inputs into `SOURCES/`, and build:

```sh
module_src="$PWD"
rpmtop=$(mktemp -d)
mkdir -p "$rpmtop"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
python3 packaging/pdfium/repack.py --cache /path/to/pdfium-cache --output "$rpmtop/repack"
cp "$rpmtop/repack/qore-pdfium_148.0.7778+ds.orig.tar.xz" "$rpmtop/SOURCES/"
cp "$module_src/packaging/pdfium/rpm/build.py" \
   "$module_src/packaging/pdfium/rpm/fedora-shared-library.patch" \
   "$module_src/packaging/pdfium/debian/tests/api.c" \
   "$module_src/packaging/pdfium/debian/copyright" \
   "$rpmtop/SOURCES/"
cp "$module_src/packaging/pdfium/rpm/qore-pdfium.spec" "$rpmtop/SPECS/"
rpmbuild --define "_topdir $rpmtop" --define "_smp_build_ncpus 8" -ba "$rpmtop/SPECS/qore-pdfium.spec"
```

On Fedora, `openjpeg-devel` provides `pkgconfig(libopenjp2)` and
`zlib-ng-compat-devel` provides `pkgconfig(zlib)`. The build uses system Clang
(`%global toolchain clang`, `clang_base_path="/usr"`), detects the installed
Clang major version and `compiler-rt` runtime directory automatically, links
with the system linker (`use_lld=false`; set `RPM_USE_LLD=true` to use `lld`),
and installs PDFium and bundled third-party license notices into `%license`.
Build and test natively on `x86_64` and `aarch64`.
