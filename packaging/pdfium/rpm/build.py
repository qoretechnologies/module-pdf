#!/usr/bin/python3
# Copyright (C) 2026 Qore Technologies, s.r.o.
# SPDX-License-Identifier: MIT
"""Configure, install, and clean the PDFium 148 RPM build."""
import argparse
import json
import os
import pathlib
import platform
import re
import shlex
import shutil
import subprocess
import sys

MACHINE_TO_CPU = {
    'x86_64': 'x64',
    'aarch64': 'arm64',
}

GN_ARGS_TEMPLATE = (
    'is_debug=false '
    'is_component_build=false '
    'pdf_is_standalone=true '
    'pdf_enable_v8=false '
    'pdf_enable_xfa=false '
    'pdf_use_skia=false '
    'use_sysroot=false '
    'clang_use_chrome_plugins=false '
    'treat_warnings_as_errors=false '
    'target_os="linux" '
    'target_cpu="{cpu}" '
    'use_custom_libcxx=false '
    'is_clang=true '
    'clang_base_path="{clang_base_path}" '
    'clang_version="{clang_version}" '
    'use_lld={use_lld} '
    'use_siso=false '
    'use_remoteexec=false '
    'pdf_bundle_freetype=false '
    'use_system_freetype=true '
    'use_system_lcms2=true '
    'use_system_libopenjpeg2=true '
    'use_system_libpng=true '
    'use_system_libtiff=true '
    'use_system_zlib=true '
    'use_system_libjpeg=true '
    'symbol_level=2 '
    'use_debug_fission=false '
    'forbid_non_component_debug_builds=false '
    'use_thin_lto=false '
    'use_allocator_shim=false '
    'use_partition_alloc_as_malloc=false '
    'enable_rust=false'
)


def run(*args, **kwargs):
    return subprocess.check_output(args, text=True, **kwargs).strip()


def filter_flags(raw_flags, *, is_ldflags=False):
    """Strip flags incompatible with building a Chromium shared library via Clang."""
    tokens = shlex.split(raw_flags)
    result = []
    for tok in tokens:
        # Avoid GCC-only specs files if built outside %%global toolchain clang.
        if tok.startswith('-specs='):
            continue
        # Disable LTO to match Debian and avoid mixed-linker issues.
        if tok in ('-flto', '-ffat-lto-objects') or tok.startswith('-flto='):
            continue
        if is_ldflags:
            # Shared library targets pass -shared; -pie overrides/conflicts with it.
            if tok == '-pie':
                continue
        else:
            # Chromium compiles shared library objects with -fPIC; -fPIE conflicts.
            if tok == '-fPIE':
                continue
            # redhat-hardened-clang.cfg expands to -fPIE; skip it for the DSO.
            if tok.startswith('--config=') and 'redhat-hardened-clang.cfg' in tok:
                continue
        if is_ldflags and tok.startswith('--config=') and 'redhat-hardened-clang-ld.cfg' in tok:
            continue
        result.append(tok)
    return result


def detect_clang(cc):
    version_out = run(cc, '--version')
    match = re.search(r'clang version\s+(\d+)', version_out)
    if not match:
        raise RuntimeError(f'Unable to determine clang major version from: {version_out!r}')
    major = match.group(1)
    rt_dir = os.path.realpath(run(cc, '--print-runtime-dir'))
    rt_path = pathlib.Path(rt_dir)
    if not rt_path.is_dir():
        raise RuntimeError(f'Clang runtime directory does not exist: {rt_dir}')
    # Fedora ships libclang_rt.builtins.a (empty suffix); Debian/Ubuntu use -<arch>.
    if (rt_path / 'libclang_rt.builtins.a').is_file():
        rt_suffix = ''
    else:
        candidates = sorted(rt_path.glob('libclang_rt.builtins-*.a'))
        if len(candidates) != 1:
            raise RuntimeError(
                f'Expected unique libclang_rt.builtins*.a in {rt_dir}, found: {candidates}'
            )
        name = candidates[0].name
        rt_suffix = name[len('libclang_rt.builtins'):-len('.a')]
    clang_real = pathlib.Path(os.path.realpath(cc))
    # Expect <base>/bin/clang[-<ver>].
    if clang_real.parent.name == 'bin':
        base_path = str(clang_real.parent.parent)
    else:
        base_path = '/usr'
    return base_path, major, rt_dir, rt_suffix


def configure(_args):
    machine = platform.machine()
    if machine not in MACHINE_TO_CPU:
        raise RuntimeError(f'Unsupported host architecture for PDFium RPM build: {machine}')
    cpu = MACHINE_TO_CPU[machine]

    cc = os.environ.get('CC', '/usr/bin/clang')
    jobs = os.environ.get('RPM_BUILD_JOBS', '1')
    use_lld = os.environ.get('RPM_USE_LLD', 'false')
    if use_lld not in ('true', 'false'):
        raise RuntimeError(f'RPM_USE_LLD must be "true" or "false", got {use_lld!r}')

    base_path, clang_major, rt_dir, rt_suffix = detect_clang(cc)

    cppflags = ['-U_FORTIFY_SOURCE']
    cflags = filter_flags(os.environ.get('RPM_BUILD_CFLAGS', ''))
    cxxflags = filter_flags(os.environ.get('RPM_BUILD_CXXFLAGS', ''))
    ldflags = filter_flags(os.environ.get('RPM_BUILD_LDFLAGS', ''), is_ldflags=True)

    gni_dir = pathlib.Path('rpm')
    gni_dir.mkdir(exist_ok=True)
    (gni_dir / 'buildflags.gni').write_text(
        ''.join([
            f'rpm_cppflags = {json.dumps(cppflags)}\n',
            f'rpm_cflags = {json.dumps(cflags)}\n',
            f'rpm_cxxflags = {json.dumps(cxxflags)}\n',
            f'rpm_ldflags = {json.dumps(ldflags)}\n',
            f'rpm_clang_runtime_dir = {json.dumps(rt_dir)}\n',
            f'rpm_clang_rt_suffix = {json.dumps(rt_suffix)}\n',
        ])
    )
    pathlib.Path('build/config/gclient_args.gni').write_text(
        'build_with_chromium = false\ncheckout_android = false\ncheckout_skia = false\n'
    )
    # Preserve original GN files so repeated configures remain idempotent.
    for lib in ('icu', 'brotli'):
        dest = pathlib.Path('third_party') / lib / 'BUILD.gn'
        backup = dest.with_suffix('.gn.orig')
        if not backup.exists():
            shutil.copy2(dest, backup)
        shutil.copy2(pathlib.Path('build/linux/unbundle') / (lib + '.gn'), dest)

    subprocess.run(
        ['python3', 'build/gen.py', '--no-last-commit-position', '--no-static-libstdc++'],
        cwd='gn-src',
        check=True,
    )
    pathlib.Path('gn-src/out/last_commit_position.h').write_text(
        '#define LAST_COMMIT_POSITION_NUM 2342\n'
        '#define LAST_COMMIT_POSITION "2342 (129ce6b9af1a)"\n'
    )
    subprocess.run(['ninja', '-C', 'gn-src/out', f'-j{jobs}', 'gn'], check=True)
    gn_args = GN_ARGS_TEMPLATE.format(
        cpu=cpu,
        clang_base_path=base_path,
        clang_version=clang_major,
        use_lld=use_lld,
    )
    subprocess.run(['gn-src/out/gn', 'gen', 'out/Release', f'--args={gn_args}'], check=True)


def collect_licenses(dest_dir, copyright_file=None):
    """Copy PDFium and bundled third-party license notices preserving relative paths."""
    dest = pathlib.Path(dest_dir)
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True, exist_ok=True)
    roots = [
        pathlib.Path('LICENSE'),
        pathlib.Path('AUTHORS'),
        pathlib.Path('buildtools/LICENSE'),
        pathlib.Path('gn-src/LICENSE'),
    ]
    copied = 0
    for rel in roots:
        if rel.is_file():
            target = dest / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(rel, target)
            copied += 1
    skip_dirs = {'test', 'tests', 'testdata', 'examples', 'docs', 'doc', 'fuzz'}
    name_re = re.compile(r'^(license|copying|notice)', re.IGNORECASE)
    for base in (pathlib.Path('third_party'), pathlib.Path('base/allocator/partition_allocator')):
        if not base.is_dir():
            continue
        for cur, dirs, files in os.walk(base):
            dirs[:] = sorted(d for d in dirs if d not in skip_dirs)
            for fname in sorted(files):
                if not name_re.match(fname):
                    continue
                if fname.lower().endswith('.html'):
                    continue
                rel = pathlib.Path(cur) / fname
                target = dest / rel
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(rel, target)
                copied += 1
    if copyright_file:
        shutil.copy2(copyright_file, dest / 'copyright')
        copied += 1
    if copied < 10:
        raise RuntimeError(f'Unexpectedly few license files collected: {copied}')


def install(args):
    destdir = pathlib.Path(args.destdir)
    libdir = pathlib.Path(args.libdir.lstrip('/'))
    includedir = pathlib.Path(args.includedir.lstrip('/'))

    target_libdir = destdir / libdir
    target_libdir.mkdir(parents=True, exist_ok=True)
    shutil.copy2('out/Release/libpdfium-qore148.so.0', target_libdir)

    link = target_libdir / 'libpdfium-qore148.so'
    if link.is_symlink() or link.exists():
        link.unlink()
    link.symlink_to('libpdfium-qore148.so.0')

    target_incdir = destdir / includedir / 'pdfium-qore'
    target_incdir.mkdir(parents=True, exist_ok=True)
    for header in sorted(pathlib.Path('public').glob('*.h')):
        shutil.copy2(header, target_incdir)

    pc_dir = target_libdir / 'pkgconfig'
    pc_dir.mkdir(parents=True, exist_ok=True)
    prefix = '/usr'
    abs_libdir = str(pathlib.Path(args.libdir))
    abs_incdir = str(pathlib.Path(args.includedir) / 'pdfium-qore')
    (pc_dir / 'pdfium-qore.pc').write_text(
        f'prefix={prefix}\n'
        f'libdir={abs_libdir}\n'
        f'includedir={abs_incdir}\n\n'
        'Name: PDFium for Qore\n'
        'Description: PDFium milestone 148 C API\n'
        'Version: 148.0.7778\n'
        'Libs: -L${libdir} -lpdfium-qore148\n'
        'Cflags: -I${includedir} -DFPDF_SHARED\n'
    )
    if args.licenses_dir:
        collect_licenses(args.licenses_dir, copyright_file=args.copyright)


def clean(_args):
    for directory in ('out', 'gn-src/out', 'rpm', 'rpm-licenses'):
        shutil.rmtree(directory, ignore_errors=True)
    pathlib.Path('build/config/gclient_args.gni').unlink(missing_ok=True)
    for lib in ('icu', 'brotli'):
        dest = pathlib.Path('third_party') / lib / 'BUILD.gn'
        backup = dest.with_suffix('.gn.orig')
        if backup.exists():
            backup.replace(dest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    sub.add_parser('configure')
    p_install = sub.add_parser('install')
    p_install.add_argument('--destdir', required=True)
    p_install.add_argument('--libdir', required=True)
    p_install.add_argument('--includedir', required=True)
    p_install.add_argument('--licenses-dir', default=None)
    p_install.add_argument('--copyright', default=None)
    sub.add_parser('clean')
    args = parser.parse_args()
    {'configure': configure, 'install': install, 'clean': clean}[args.command](args)


if __name__ == '__main__':
    main()
