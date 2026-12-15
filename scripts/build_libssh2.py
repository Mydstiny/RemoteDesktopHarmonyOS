#!/usr/bin/env python3
"""Build the pinned, allocator-compatible libssh2 for ARM64 OHOS or an ARM64 host."""

import argparse
import hashlib
import json
import platform
import shutil
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent
VERSION = '1.11.1'
SOURCE_SHA256 = 'd9ec76cbe34db98eec3539fe2c899d26b0c837cb3eb466a56b0f109cabf658f7'
UPSTREAM_PATCH = '3186a1a7ce972cf6f457ee45d0e1351c3c88d74c'
ARCHIVE = ROOT / 'libs/libssh2/source' / f'libssh2-{VERSION}.tar.gz'
PATCH = ROOT / 'scripts/patches/libssh2/0001-openssl-ecdsa-allocator-ownership.patch'


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, help='new output directory')
    parser.add_argument('--ohos-native', type=Path, help='DevEco OpenHarmony native SDK directory')
    parser.add_argument('--cmake', type=Path, help='ARM64 host CMake executable')
    parser.add_argument('--openssl-root', type=Path, help='ARM64 host OpenSSL 3 installation')
    parser.add_argument('--sanitize', choices=('address', 'undefined'), help='instrument the host library')
    args = parser.parse_args()
    if args.output.exists() or args.output.is_symlink():
        parser.error('choose a new output directory')

    native = args.ohos_native
    flags = []
    if native is not None:
        if args.cmake or args.openssl_root or args.sanitize:
            parser.error('the OHOS build uses the SDK tools and bundled ARM64 OpenSSL')
        native = native.resolve()
        tools = native / 'build-tools/cmake/bin'
        cmake, ninja = tools / 'cmake', tools / 'ninja'
        ssl = ROOT / 'libs/openssl/install/arm64-v8a'
        options = [
            f'-DCMAKE_TOOLCHAIN_FILE={native / "build/cmake/ohos.toolchain.cmake"}',
            '-DOHOS_ARCH=arm64-v8a', '-DOHOS_STL=c++_shared',
            f'-DOPENSSL_INCLUDE_DIR={ssl / "include"}',
            f'-DOPENSSL_CRYPTO_LIBRARY={ssl / "lib/libcrypto.a"}',
            f'-DOPENSSL_SSL_LIBRARY={ssl / "lib/libssl.a"}',
            # zlib@openssh.com compression (SSH-09) uses the target system zlib, which is not redistributed.
            f'-DZLIB_INCLUDE_DIR={native / "sysroot/usr/include"}',
            f'-DZLIB_LIBRARY={native / "sysroot/usr/lib/aarch64-linux-ohos/libz.so"}',
        ]
    else:
        if platform.machine().lower() not in ('arm64', 'aarch64') or not args.openssl_root:
            parser.error('an ARM64 host and --openssl-root are required')
        cmake_command = args.cmake or shutil.which('cmake')
        if cmake_command is None:
            parser.error('CMake was not found, supply --cmake')
        cmake = Path(cmake_command).resolve()
        ninja = cmake.with_name('ninja')
        if not ninja.is_file():
            ninja_command = shutil.which('ninja')
            if ninja_command is None:
                parser.error('Ninja was not found next to CMake or on PATH')
            ninja = Path(ninja_command)
        options = [f'-DOPENSSL_ROOT_DIR={args.openssl_root.resolve()}']
        if platform.system() == 'Darwin':
            options.append('-DCMAKE_OSX_ARCHITECTURES=arm64')
        if args.sanitize:
            flags.extend([f'-fsanitize={args.sanitize}', '-fno-omit-frame-pointer'])

    if sha256(ARCHIVE) != SOURCE_SHA256:
        raise SystemExit('libssh2 source SHA-256 mismatch')
    with tempfile.TemporaryDirectory(prefix='remotedesk-libssh2-') as scratch_name:
        scratch = Path(scratch_name).resolve()
        subprocess.run(['tar', '-xzf', ARCHIVE, '-C', scratch], check=True)
        source = scratch / f'libssh2-{VERSION}'
        with PATCH.open('rb') as patch:
            subprocess.run(['patch', '-p1', '--forward', '--batch'], cwd=source, stdin=patch, check=True)
        build = scratch / 'build'
        flags.append(f'-ffile-prefix-map={scratch}=libssh2')
        subprocess.run([
            cmake, '-S', source, '-B', build, '-G', 'Ninja', f'-DCMAKE_MAKE_PROGRAM={ninja}',
            '-DCMAKE_BUILD_TYPE=' + ('Release' if native else 'RelWithDebInfo'),
            '-DCMAKE_POSITION_INDEPENDENT_CODE=ON', f'-DCMAKE_C_FLAGS={" ".join(flags)}',
            '-DBUILD_STATIC_LIBS=ON', '-DBUILD_SHARED_LIBS=OFF', '-DBUILD_EXAMPLES=OFF',
            '-DBUILD_TESTING=OFF', '-DENABLE_ZLIB_COMPRESSION=ON', '-DCRYPTO_BACKEND=OpenSSL',
            *options,
        ], check=True)
        subprocess.run([cmake, '--build', build, '--target', 'libssh2_static', '--parallel', '4'], check=True)
        (args.output / 'lib').mkdir(parents=True)
        library = args.output / 'lib/libssh2.a'
        shutil.copyfile(build / 'src/libssh2.a', library)
        if native is None:
            shutil.copytree(source / 'include', args.output / 'include', ignore=shutil.ignore_patterns('Makefile*'))
        else:
            sdk = json.loads((native / 'oh-uni-package.json').read_text())
            metadata = {
                'schema': 1,
                'version': VERSION,
                'license': 'BSD-3-Clause',
                'source': f'https://libssh2.org/download/libssh2-{VERSION}.tar.gz',
                'sourceSha256': SOURCE_SHA256,
                'upstreamAllocatorFix': UPSTREAM_PATCH,
                'patches': {PATCH.name: sha256(PATCH)},
                'target': 'aarch64-linux-ohos',
                'abi': 'arm64-v8a',
                'nativeSdkApi': sdk['apiVersion'],
                'nativeSdkVersion': sdk['version'],
                'cryptoBackend': 'OpenSSL',
                'zlibCompression': True,
                'zlibInputs': {
                    'sysroot/usr/include/zlib.h': sha256(native / 'sysroot/usr/include/zlib.h'),
                },
                'opensslInputs': {
                    name: sha256(ssl / name) for name in (
                        'lib/libcrypto.a', 'lib/libssl.a', 'include/openssl/opensslv.h',
                    )
                },
                'files': {'lib/libssh2.a': sha256(library)},
            }
            (args.output / 'BUILD_METADATA.json').write_text(json.dumps(metadata, indent=2) + '\n')


if __name__ == '__main__':
    main()
