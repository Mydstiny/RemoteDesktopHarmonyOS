#!/usr/bin/env python3
"""Verify the full offline JPEG supply chain, ABI bytes and distribution records."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import tarfile
from update_vnc_jpeg_compliance import ASSET, FILE_PREFIX, PREFIX, SOURCE_LICENSE, digest, managed_paths, notice_text

ROOT = Path(__file__).resolve().parents[1]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def archive_machine(path, expected):
    data = path.read_bytes()
    require(data.startswith(b'!<arch>\n'), 'Expected a static ar archive')
    offset = 8; count = 0
    while offset < len(data):
        header = data[offset:offset + 60]
        require(len(header) == 60 and header[58:60] == b'`\n', 'Malformed ar header')
        try:
            size = int(header[48:58].decode().strip())
        except (ValueError, UnicodeDecodeError) as error:
            raise ValueError('Malformed ar size') from error
        require(size >= 0 and size <= len(data) - offset - 60, 'ar member is truncated')
        member = data[offset + 60:offset + 60 + size]
        name = header[:16].decode('ascii').strip()
        if name not in ['/', '//', '/SYM64/'] and not name.startswith('__.SYMDEF'):
            require(member.startswith(b'\x7fELF') and len(member) >= 20 and member[4:6] == b'\x02\x01', 'Non-ELF64 object in JPEG ABI')
            require(int.from_bytes(member[18:20], 'little') == expected, 'Wrong JPEG object architecture')
            count += 1
        offset += 60 + size + size % 2
    require(offset == len(data) and count > 0, 'Invalid or empty ar archive')
    return count


def verify(root):
    lock_path = root / 'docs/compliance/VNC_JPEG_DEPENDENCIES.lock.json'
    lock = json.loads(lock_path.read_text(encoding='utf-8')); source = lock['source']
    require(lock['schema'] == 1 and source['version'] == '3.2.1' and source['patches'] == [], 'Unexpected JPEG source profile')
    require(source['primaryFingerprint'] == '0338C8D8D9FDA62CF9C421BD7EC2DBB6F4DBF434', 'Unrecognized JPEG signing key')
    require({p.relative_to(root).as_posix() for p in (root / 'libs/jpeg-turbo-source').rglob('*') if p.is_file()} ==
            {source['archive'], source['signaturePath'], source['publicKeyPath']}, 'Unknown source distribution file')
    for key, checksum in [('archive', 'sha256'), ('signaturePath', 'signatureSha256'), ('publicKeyPath', 'publicKeySha256')]:
        path = Path(source[key])
        require(not path.is_absolute() and '..' not in path.parts and not (root / path).is_symlink(), 'Unsafe source path')
        require(digest(root / path) == source[checksum], 'Source/signing material checksum mismatch')
    require(source['sha256'] in (root / 'entry/src/main/cpp/cmake/VncJpeg.cmake').read_text(encoding='utf-8'), 'CMake source pin mismatch')
    with tarfile.open(root / source['archive']) as tar:
        originals = {}
        for path in ['src/turbojpeg.h', *lock['noticeSources']]:
            member = tar.getmember(source['directory'] + '/' + path)
            require(member.isfile() and member.size < 1024 * 1024, 'Unsafe source notice/header')
            originals[path] = tar.extractfile(member).read()
    expected_config = {'static': True, 'shared': False, 'pic': True, 'lto': False, 'turbojpeg': True,
        'tools': False, 'tests': False, 'java': False, 'simd': True, 'requireSimd': True,
        'bundledSpng': True, 'bundledZlib': True, 'cStandard': 99, 'functionSections': True}
    require(lock['configuration'] == expected_config, 'Unsafe JPEG dependency configuration')
    counts = {}
    for abi, machine in [('arm64-v8a', 183), ('x86_64', 62)]:
        base = root / 'libs/jpeg-turbo-ohos' / abi
        require(not any(p.is_symlink() for p in base.rglob('*')), 'Symlink in dependency output')
        manifest_path = base / 'manifest.json'; manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
        require(manifest['schema'] == 1 and manifest['architecture'] == abi, 'Wrong ABI manifest')
        require(manifest['generator'] == 'scripts/build_vnc_jpeg.py' and
                manifest['generatorSha256'] == digest(root / manifest['generator']), 'Stale JPEG generator identity')
        require(manifest['generatorSupportSha256'] == {'scripts/build_fido2_ohos.py': digest(root / 'scripts/build_fido2_ohos.py')},
                'Stale generator-support identity')
        require(manifest['sourceLockSha256'] == digest(lock_path) and manifest['source'] == source and
                manifest['bundledComponents'] == lock['bundledComponents'], 'Source lock or bundled-component mismatch')
        require(manifest['configuration'] == expected_config and manifest['hostSanitizers'] is False and
                manifest['hostUpstreamTests'] is False, 'Not a production ABI profile')
        require({p.relative_to(base).as_posix() for p in base.rglob('*') if p.is_file()} ==
                set(manifest['files']) | {'manifest.json'}, 'Unmanifested dependency output')
        for path, checksum in manifest['files'].items():
            relative = Path(path)
            require(not relative.is_absolute() and '..' not in relative.parts and digest(base / relative) == checksum, 'Artifact byte mismatch: ' + path)
        require((base / 'include/turbojpeg.h').read_bytes() == originals['src/turbojpeg.h'], 'Header differs from signed source')
        for relative in lock['noticeSources']:
            require((base / 'licenses' / relative.replace('/', '-')).read_bytes() == originals[relative], 'Changed/missing upstream notice')
        for name in ['compilerSha256', 'toolchainSha256', 'sdkPackageSha256', *(['nasmSha256'] if abi == 'x86_64' else [])]:
            require(re.fullmatch('[a-f0-9]{64}', manifest['toolchain'][name]) is not None, 'Missing build-input identity')
        if abi == 'x86_64':
            require(manifest['toolchain']['nasmVersion'] == lock['buildTool']['version'], 'Wrong NASM version')
        require(not re.search(r'/Users/|/Volumes/|[A-Za-z]:\\Users\\', manifest_path.read_text(encoding='utf-8')), 'Private host path in manifest')
        counts[abi] = archive_machine(base / 'lib/libturbojpeg.a', machine)
    require((root / ASSET).read_text(encoding='utf-8') == notice_text(root, lock), 'Packaged notice text mismatch')
    sbom = json.loads((root / 'docs/compliance/SBOM.spdx.json').read_text(encoding='utf-8'))
    files = {p['fileName'].removeprefix('./'): p for p in sbom['files']}
    packages = {p['SPDXID']: p for p in sbom['packages']}
    pid = PREFIX + 'libjpeg-turbo'; require(pid in packages, 'Missing JPEG SPDX package')
    package = packages[pid]
    require(package['versionInfo'] == source['version'] and package['licenseDeclared'] == SOURCE_LICENSE and
            source['sha256'] in package['sourceInfo'], 'SPDX JPEG source/license identity mismatch')
    hashes = (root / 'docs/compliance/THIRD_PARTY_ARTIFACTS.sha256').read_text(encoding='utf-8').splitlines()
    paths = managed_paths(root); sha1s = []; ids = set()
    for relative in paths:
        require(relative in files, 'Missing SPDX file: ' + relative)
        record = files[relative]; ids.add(record['SPDXID']); sha1s.append(digest(root / relative, 'sha1'))
        require(record['SPDXID'].startswith(FILE_PREFIX) and any(x['algorithm'] == 'SHA256' and
                x['checksumValue'] == digest(root / relative) for x in record['checksums']), 'SPDX checksum mismatch')
        require(hashes.count(digest(root / relative) + ' *' + relative) == 1, 'Missing/duplicate artifact hash')
    require(package['packageVerificationCode']['packageVerificationCodeValue'] ==
            hashlib.sha1(''.join(sorted(sha1s)).encode()).hexdigest(), 'SPDX package verification mismatch')
    contained = [x['relatedSpdxElement'] for x in sbom['relationships'] if x['spdxElementId'] == pid and x['relationshipType'] == 'CONTAINS']
    require(len(contained) == len(ids) and set(contained) == ids, 'SPDX containment mismatch')
    for component in lock['bundledComponents']:
        component_id = PREFIX + component['name']; require(component_id in packages, 'Missing bundled component')
        component_package = packages[component_id]
        require(component_package['versionInfo'] == component['version'] and component_package['licenseDeclared'] == component['license'] and
                source['sha256'] in component_package['sourceInfo'], 'Bundled component provenance mismatch')
        require(any(x['spdxElementId'] == pid and x['relationshipType'] == 'DEPENDS_ON' and
                    x['relatedSpdxElement'] == component_id for x in sbom['relationships']), 'Missing component relationship')
    require(any(x['licenseId'] == 'LicenseRef-ICC-Profile-2015' and 'International Color Consortium' in x['extractedText']
                for x in sbom.get('hasExtractedLicensingInfos', [])), 'Missing source-only ICC license')
    for relative in ['NOTICE', 'THIRD_PARTY_NOTICES.md', 'docs/compliance/SOURCE_OFFER.md']:
        require('libjpeg-turbo' in (root / relative).read_text(encoding='utf-8'), 'Missing JPEG notice/source offer')
    require(ASSET in (root / 'REUSE.toml').read_text(encoding='utf-8'), 'Missing third-party REUSE override')
    print('PASS VNC JPEG source/signature hashes, both ABI manifests/%s ELF objects, notices, SPDX and artifact hashes' % counts)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repository-root', type=Path, default=ROOT)
    verify(parser.parse_args().repository_root.resolve())
