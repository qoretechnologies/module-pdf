# Copyright (C) 2026 Qore Technologies, s.r.o.
# SPDX-License-Identifier: MIT
%global toolchain clang
%global _lto_cflags %{nil}
%global _find_debuginfo_dwz_opts %{nil}
# Chromium compiles with -ffile-compilation-dir=., so debugsourcefiles.list is empty.
%undefine _debugsource_packages
%global source_date_epoch_from_changelog 1
%global use_source_date_epoch_as_buildtime 1
%if v"%{rpmversion}" >= v"4.20"
%global build_mtime_policy clamp_to_source_date_epoch
%else
%global clamp_mtime_to_source_date_epoch 1
%endif
%bcond_without tests
%global upstream_version 148.0.7778

Name: qore-pdfium
Version: %{upstream_version}
Release: 1%{?dist}
Summary: PDF rendering library for Qore (Chromium milestone 148)
License: BSD-3-Clause AND Apache-2.0 AND MIT AND BSD-2-Clause AND libtiff AND Unicode-3.0 AND Zlib AND OFL-1.1
URL: https://pdfium.googlesource.com/pdfium/
# Local reproducible archive produced by packaging/pdfium/repack.py from the
# pinned upstream commits in packaging/pdfium/upstream.json (no upstream URL).
Source0: qore-pdfium_%{upstream_version}+ds.orig.tar.xz
Source1: build.py
Source2: api.c
Source3: copyright
Patch0: fedora-shared-library.patch
ExclusiveArch: x86_64 aarch64

BuildRequires: clang
BuildRequires: compiler-rt
BuildRequires: llvm
BuildRequires: ninja-build
BuildRequires: pkgconf-pkg-config
BuildRequires: python3
BuildRequires: python3-jinja2
BuildRequires: pkgconfig(freetype2)
BuildRequires: pkgconfig(icu-uc) >= 76
BuildRequires: pkgconfig(lcms2)
BuildRequires: pkgconfig(libopenjp2)
BuildRequires: pkgconfig(libjpeg)
BuildRequires: pkgconfig(libpng)
BuildRequires: pkgconfig(libtiff-4)
BuildRequires: pkgconfig(zlib)
BuildRequires: pkgconfig(libbrotlienc)
BuildRequires: pkgconfig(libbrotlidec)
BuildRequires: pkgconfig(glib-2.0)

%description
PDFium renders PDF pages and extracts text, with system font, color,
compression and Unicode libraries. JavaScript, XFA and Skia are disabled.
This source package builds GN and PDFium from pinned upstream commits with
no network access required during the build.

%package -n libpdfium-qore148
Summary: PDF rendering runtime library for Qore (Chromium milestone 148)

%description -n libpdfium-qore148
Shared C API library for PDFium milestone 148. The SONAME includes the
milestone because PDFium does not promise ABI compatibility between
milestones; internal C++ dependencies are private to the library.

%package -n libpdfium-qore-devel
Summary: Development files for Qore's PDFium library
Requires: libpdfium-qore148%{?_isa} = %{version}-%{release}

%description -n libpdfium-qore-devel
C headers, linker symbolic link and pkg-config metadata for the PDFium
rendering library used by the Qore PDF module.

%prep
%autosetup -n qore-pdfium-%{upstream_version}+ds -p1

%build
%{?set_build_flags}
export LC_ALL=C.UTF-8
export TZ=UTC
export CC=/usr/bin/clang
export CXX=/usr/bin/clang++
export RPM_BUILD_CFLAGS="${CFLAGS:-}"
export RPM_BUILD_CXXFLAGS="${CXXFLAGS:-}"
export RPM_BUILD_LDFLAGS="${LDFLAGS:-}"
export RPM_BUILD_JOBS="%{?_smp_build_ncpus}%{!?_smp_build_ncpus:1}"
unset CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH LIBRARY_PATH LD_LIBRARY_PATH LD_PRELOAD
python3 %{SOURCE1} configure
ninja -C out/Release -j"${RPM_BUILD_JOBS}" pdfium

%check
%if %{with tests}
%{?set_build_flags}
export LC_ALL=C.UTF-8
export TZ=UTC
unset CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH LIBRARY_PATH LD_LIBRARY_PATH LD_PRELOAD
/usr/bin/clang ${CFLAGS:-} -Ipublic %{SOURCE2} \
  -Lout/Release -l:libpdfium-qore148.so.0 ${LDFLAGS:-} \
  -o out/Release/api-test
LD_LIBRARY_PATH="$PWD/out/Release" out/Release/api-test
%endif

%install
python3 %{SOURCE1} install \
  --destdir "%{buildroot}" \
  --libdir "%{_libdir}" \
  --includedir "%{_includedir}" \
  --licenses-dir "rpm-licenses" \
  --copyright "%{SOURCE3}"

%files -n libpdfium-qore148
%license rpm-licenses/*
%doc QORE-SOURCE-MANIFEST.json
%{_libdir}/libpdfium-qore148.so.0

%files -n libpdfium-qore-devel
%{_includedir}/pdfium-qore/
%{_libdir}/libpdfium-qore148.so
%{_libdir}/pkgconfig/pdfium-qore.pc

%changelog
* Sat Jan 02 2027 David Nichols <david@qore.org> - 148.0.7778-1
- Add Fedora/RPM build recipe for PDFium milestone 148 C API library.
- Mirror the Debian packaging scope: system libraries, no V8/XFA/Skia,
  private C++ closure and milestone-specific SONAME.
