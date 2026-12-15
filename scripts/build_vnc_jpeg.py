#!/usr/bin/env python3
"""Build the pinned JPEG dependency offline; Hvigor consumes verified prebuilt ABIs."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile

from build_fido2_ohos import extract_source, resolve_sdk

ROOT = Path(__file__).resolve().parents[1]
LOCK = ROOT / 'docs/compliance/VNC_JPEG_DEPENDENCIES.lock.json'
GENERATOR = 'scripts/build_vnc_jpeg.py'


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def source_tree(workspace, verify_signature=False):
    lock = json.loads(LOCK.read_text())
    source = lock['source']
    for path, checksum in [(source['archive'], source['sha256']),
                           (source['signaturePath'], source['signatureSha256']),
                           (source['publicKeyPath'], source['publicKeySha256'])]:
        if digest(ROOT / path) != checksum:
            raise ValueError('JPEG source identity mismatch: ' + path)
    if verify_signature:
        keyring = workspace / 'keyring'
        keyring.mkdir(mode=0o700)
        subprocess.run(['gpg', '--homedir', str(keyring), '--batch', '--import',
                        str(ROOT / source['publicKeyPath'])], check=True, capture_output=True)
        result = subprocess.run(['gpg', '--homedir', str(keyring), '--batch', '--status-fd', '1',
                                 '--verify', str(ROOT / source['signaturePath']),
                                 str(ROOT / source['archive'])], check=True, capture_output=True, text=True)
        if not any(line.startswith('[GNUPG:] VALIDSIG ') and
                   line.split()[-1] == source['primaryFingerprint'] for line in result.stdout.splitlines()):
            raise ValueError('JPEG signature did not match the pinned primary key')
        (workspace / 'signature.log').write_text(result.stdout)
    return extract_source(ROOT / source['archive'], workspace, source['directory']), lock


def run(command, path, environment):
    with path.open('w') as log:
        try:
            subprocess.run([str(x) for x in command], check=True, stdout=log,
                           stderr=subprocess.STDOUT, env=environment)
        except subprocess.CalledProcessError:
            print(path.read_text(errors='replace')[-6000:])
            raise


def notices(source, output, lock):
    target = output / 'licenses'
    target.mkdir(parents=True, exist_ok=True)
    for relative in lock['noticeSources']:
        name = relative.replace('/', '-')
        shutil.copy2(source / relative, target / name)


def build(source, workspace, output, lock, native=None, abi=None, nasm=None,
          sanitize=False, upstream_tests=False):
    host = abi is None
    suffix = '.exe' if os.name == 'nt' else ''
    cmake = native / ('build-tools/cmake/bin/cmake' + suffix) if native else shutil.which('cmake')
    if not cmake and host:
        cmake = resolve_sdk(None) / ('build-tools/cmake/bin/cmake' + suffix)
    if not cmake or not Path(cmake).is_file():
        raise ValueError('Specify an installed CMake or the OHOS native SDK')
    build_root = workspace / (abi or 'host')
    flags = ['-ffunction-sections', '-fdata-sections']
    for directory, stable in [(source, '/vnc-jpeg-source'), (workspace, '/vnc-jpeg-build'),
                               (ROOT, '/remotedesk'), *([(native, '/ohos-sdk')] if native else [])]:
        variants = {str(directory), str(directory.resolve())}
        for value in list(variants):
            if value.startswith('/private/tmp/'):
                variants.add(value.replace('/private/tmp/', '/tmp/', 1))
        flags.extend('-ffile-prefix-map=' + value + '=' + stable for value in sorted(variants))
    if sanitize:
        flags.extend(['-fsanitize=address,undefined', '-fno-omit-frame-pointer'])
    encoded_flags = subprocess.list2cmdline(flags) if os.name == 'nt' else shlex.join(flags)
    command = [cmake, '-S', source, '-B', build_root, '-DCMAKE_BUILD_TYPE=Release',
               '-DENABLE_STATIC=ON', '-DENABLE_SHARED=OFF', '-DCMAKE_POSITION_INDEPENDENT_CODE=ON',
               '-DWITH_TURBOJPEG=ON', '-DWITH_JAVA=OFF', '-DWITH_JNA=OFF',
               '-DWITH_TOOLS=' + ('ON' if upstream_tests else 'OFF'),
               '-DWITH_TESTS=' + ('ON' if upstream_tests else 'OFF'),
               '-DWITH_SYSTEM_SPNG=OFF', '-DWITH_SYSTEM_ZLIB=OFF',
               '-DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF', '-DCMAKE_C_STANDARD=99',
               '-DCMAKE_C_FLAGS=' + encoded_flags,
               '-DWITH_SIMD=' + ('OFF' if sanitize else 'ON'),
               '-DREQUIRE_SIMD=' + ('OFF' if host else 'ON')]
    toolchain = {}
    if native:
        tool = native / 'build/cmake/ohos.toolchain.cmake'
        command += ['-G', 'Ninja', '-DCMAKE_TOOLCHAIN_FILE=' + str(tool),
                    '-DCMAKE_MAKE_PROGRAM=' + str(native / ('build-tools/cmake/bin/ninja' + suffix)),
                    '-DOHOS_ARCH=' + abi]
        toolchain = {name: digest(native / path) for name, path in [
            ('compilerSha256', 'llvm/bin/clang' + suffix),
            ('toolchainSha256', 'build/cmake/ohos.toolchain.cmake'),
            ('sdkPackageSha256', 'oh-uni-package.json')]}
        toolchain['sdkVersion'] = json.loads((native / 'oh-uni-package.json').read_text())['version']
    if abi == 'x86_64':
        if not nasm:
            raise ValueError('x86_64 requires an explicit NASM ' + lock['buildTool']['version'])
        version = subprocess.check_output([str(nasm), '-v'], text=True)
        if not re.match(r'NASM version ' + re.escape(lock['buildTool']['version']) + r'(?:\s|$)', version):
            raise ValueError('Wrong NASM version')
        command.append('-DCMAKE_ASM_NASM_COMPILER=' + str(nasm.resolve()))
        toolchain['nasmSha256'] = digest(nasm)
        toolchain['nasmVersion'] = lock['buildTool']['version']
    environment = dict(os.environ, SOURCE_DATE_EPOCH=str(lock['source']['sourceDateEpoch']))
    run(command, workspace / ((abi or 'host') + '-configure.log'), environment)
    targets = [] if upstream_tests else ['--target', 'turbojpeg-static', *(['jpeg-static'] if host else [])]
    run([cmake, '--build', build_root, *targets, '-j', '8'],
        workspace / ((abi or 'host') + '-build.log'), environment)
    (output / 'lib').mkdir(parents=True, exist_ok=True)
    (output / 'include').mkdir(exist_ok=True)
    shutil.copy2(build_root / 'libturbojpeg.a', output / 'lib/libturbojpeg.a')
    shutil.copy2(source / 'src/turbojpeg.h', output / 'include/turbojpeg.h')
    if host:
        shutil.copy2(build_root / 'libjpeg.a', output / 'lib/libjpeg.a')
        for name in ['jpeglib.h', 'jmorecfg.h', 'jerror.h']:
            shutil.copy2(source / 'src' / name, output / 'include' / name)
        shutil.copy2(build_root / 'jconfig.h', output / 'include/jconfig.h')
    notices(source, output, lock)
    manifest = {'schema': 1, 'architecture': abi or 'host', 'generator': GENERATOR,
                'generatorSha256': digest(ROOT / GENERATOR), 'sourceLockSha256': digest(LOCK),
                'generatorSupportSha256': {'scripts/build_fido2_ohos.py': digest(ROOT / 'scripts/build_fido2_ohos.py')},
                'source': lock['source'], 'bundledComponents': lock['bundledComponents'],
                'configuration': lock['configuration'] if not host else dict(lock['configuration'],
                    simd=not sanitize, requireSimd=False, tools=upstream_tests, tests=upstream_tests),
                'toolchain': toolchain,
                'hostSanitizers': sanitize, 'hostUpstreamTests': upstream_tests,
                'files': {p.relative_to(output).as_posix(): digest(p) for p in sorted(output.rglob('*'))
                          if p.is_file() and p.name != 'manifest.json'}}
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    if upstream_tests:
        ctest = Path(cmake).with_name('ctest' + suffix)
        run([ctest, '--test-dir', build_root, '--output-on-failure', '-j', '8'],
            workspace / 'host-test.log', environment)
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('target', choices=['all', 'arm64-v8a', 'x86_64', 'host'])
    parser.add_argument('--native-sdk')
    parser.add_argument('--nasm', type=Path)
    parser.add_argument('--output-root', type=Path)
    parser.add_argument('--workspace', type=Path)
    parser.add_argument('--verify-signature', action='store_true')
    parser.add_argument('--sanitize', action='store_true')
    parser.add_argument('--upstream-tests', action='store_true')
    args = parser.parse_args()
    host = args.target == 'host'
    if not host and (args.sanitize or args.upstream_tests):
        parser.error('Host-only validation options may not change production ABI configuration')
    workspace = (args.workspace or Path(tempfile.mkdtemp(prefix='vnc-jpeg-build-'))).resolve()
    workspace.mkdir(parents=True, exist_ok=True)
    if any(workspace.iterdir()):
        raise ValueError('Use a fresh empty build workspace')
    source, lock = source_tree(workspace, args.verify_signature)
    output = (args.output_root or (workspace / 'install' if host else ROOT / 'libs/jpeg-turbo-ohos')).resolve()
    if host:
        build(source, workspace, output, lock, sanitize=args.sanitize, upstream_tests=args.upstream_tests)
    else:
        native = resolve_sdk(args.native_sdk)
        for abi in ['arm64-v8a', 'x86_64'] if args.target == 'all' else [args.target]:
            build(source, workspace, output / abi, lock, native=native, abi=abi, nasm=args.nasm)
    print('JPEG dependency build PASS; workspace=' + str(workspace) + '; output=' + str(output))


if __name__ == '__main__':
    main()
