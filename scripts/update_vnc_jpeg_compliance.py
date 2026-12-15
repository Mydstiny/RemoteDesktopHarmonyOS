#!/usr/bin/env python3
"""Refresh only the explicitly owned JPEG SBOM/hash/packaged-notice records."""
import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PREFIX = 'SPDXRef-Package-VncJpeg-'
FILE_PREFIX = 'SPDXRef-File-VncJpeg-'
ASSET = 'entry/src/main/resources/rawfile/vnc-jpeg-notices.txt'
RUNTIME_LICENSE = 'BSD-3-Clause AND IJG AND Zlib AND BSD-2-Clause AND libpng-2.0'
SOURCE_LICENSE = RUNTIME_LICENSE + ' AND MIT AND LicenseRef-ICC-Profile-2015'


def digest(path, algorithm='sha256'):
    return hashlib.new(algorithm, Path(path).read_bytes()).hexdigest()


def notice_text(root, lock):
    base = root / 'libs/jpeg-turbo-ohos/arm64-v8a/licenses'
    text = 'This software is based in part on the work of the Independent JPEG Group.\n'
    text += 'libjpeg-turbo ' + lock['source']['version'] + '; source and corresponding notices:\n'
    text += lock['source']['url'] + '\n'
    for source in lock['noticeSources']:
        text += '\n===== ' + source + ' =====\n\n' + (base / source.replace('/', '-')).read_text() + '\n'
    return text.rstrip('\n') + '\n'


def managed_paths(root):
    paths = []
    for folder in ['libs/jpeg-turbo-source', 'libs/jpeg-turbo-ohos']:
        paths += [p.relative_to(root).as_posix() for p in (root / folder).rglob('*') if p.is_file()]
    return sorted(paths + [ASSET])


def file_license(path):
    if path.endswith(('.sig', 'LJT-GPG-KEY')):
        return 'NONE'  # Factual public signing material, not an executable program.
    if path.endswith('/manifest.json'):
        return 'AGPL-3.0-or-later'
    if path.endswith('.tar.gz') or path == ASSET:
        return SOURCE_LICENSE
    if path.endswith('testimages-LICENSE.txt'):
        return 'MIT AND LicenseRef-ICC-Profile-2015 AND IJG AND BSD-3-Clause'
    if path.endswith('src-spng-LICENSE'):
        return 'BSD-2-Clause'
    if path.endswith('libpng-LICENSE.txt'):
        return 'libpng-2.0'
    if path.endswith('src-spng-zlib-LICENSE'):
        return 'Zlib'
    if path.endswith('README.ijg'):
        return 'IJG'
    if path.endswith(('LICENSE.md', 'turbojpeg.h')):
        return 'BSD-3-Clause AND IJG'
    return RUNTIME_LICENSE


def update(root=ROOT):
    lock = json.loads((root / 'docs/compliance/VNC_JPEG_DEPENDENCIES.lock.json').read_text())
    (root / ASSET).write_text(notice_text(root, lock))
    sbom_path = root / 'docs/compliance/SBOM.spdx.json'
    sbom = json.loads(sbom_path.read_text())
    old_packages = {p['SPDXID'] for p in sbom['packages'] if p['SPDXID'].startswith(PREFIX)}
    old_files = {p['SPDXID'] for p in sbom['files'] if p['SPDXID'].startswith(FILE_PREFIX)}
    owned = old_packages | old_files
    sbom['packages'] = [p for p in sbom['packages'] if p['SPDXID'] not in owned]
    sbom['files'] = [p for p in sbom['files'] if p['SPDXID'] not in owned]
    sbom['relationships'] = [p for p in sbom['relationships'] if p['spdxElementId'] not in owned and p['relatedSpdxElement'] not in owned]
    paths = managed_paths(root)
    sha1s = []
    package_id = PREFIX + 'libjpeg-turbo'
    for relative in paths:
        path = root / relative
        sha1 = digest(path, 'sha1'); sha1s.append(sha1)
        fid = FILE_PREFIX + hashlib.sha256(relative.encode()).hexdigest()[:24]
        license_id = file_license(relative)
        sbom['files'].append({'fileName': './' + relative, 'SPDXID': fid,
            'fileTypes': ['ARCHIVE' if relative.endswith(('.a', '.tar.gz')) else 'TEXT'],
            'checksums': [{'algorithm': 'SHA1', 'checksumValue': sha1},
                          {'algorithm': 'SHA256', 'checksumValue': digest(path)}],
            'licenseConcluded': license_id, 'licenseInfoInFiles': re.split(r'\s+AND\s+', license_id),
            'copyrightText': 'Upstream authors; exact full notices in the source archive and packaged notice text'})
        sbom['relationships'].append({'spdxElementId': package_id, 'relationshipType': 'CONTAINS', 'relatedSpdxElement': fid})
    source = lock['source']
    sbom['packages'].append({'name': 'libjpeg-turbo-ohos', 'SPDXID': package_id,
        'versionInfo': source['version'], 'downloadLocation': source['url'], 'filesAnalyzed': True,
        'packageVerificationCode': {'packageVerificationCodeValue': hashlib.sha1(''.join(sorted(sha1s)).encode()).hexdigest()},
        'licenseConcluded': SOURCE_LICENSE, 'licenseDeclared': SOURCE_LICENSE,
        'copyrightText': 'See libs/jpeg-turbo-ohos/*/licenses/ and the unmodified signed source archive',
        'sourceInfo': 'Signed release archive SHA256=' + source['sha256'] + '; revision=' + source['revision'] +
            '; signing primary key=' + source['primaryFingerprint'],
        'comment': 'Shipped static archives include the pinned libspng/private prefixed zlib code. Source-only test ICC profiles retain their separate MIT/ICC notices; they are not linked into the HAP.'})
    sbom['relationships'].append({'spdxElementId': 'SPDXRef-Package-RemoteDeskHarmonyOS', 'relationshipType': 'DEPENDS_ON', 'relatedSpdxElement': package_id})
    for component in lock['bundledComponents']:
        cid = PREFIX + component['name']
        sbom['packages'].append({'name': component['name'] + '-bundled-in-libjpeg-turbo', 'SPDXID': cid,
            'versionInfo': component['version'], 'downloadLocation': source['url'], 'filesAnalyzed': False,
            'licenseConcluded': component['license'], 'licenseDeclared': component['license'],
            'copyrightText': 'See retained original ' + component['path'] + ' notices',
            'sourceInfo': 'Contained in parent signed source archive SHA256=' + source['sha256'] + '; path=' + component['path'],
            'comment': 'Not a separately downloaded or independently patched library. Byte-level outputs are analyzed by the containing JPEG package.'})
        sbom['relationships'].append({'spdxElementId': package_id, 'relationshipType': 'DEPENDS_ON', 'relatedSpdxElement': cid})
    icc = ('Copyright International Color Consortium, 2015\n\n'
           'This profile is made available by the International Color Consortium, and may\n'
           'be copied, distributed, embedded, made, used, and sold without restriction.\n'
           'Altered versions of this profile shall have the original identification and\n'
           'copyright information removed and shall not be misrepresented as the original\nprofile.')
    infos = [x for x in sbom.get('hasExtractedLicensingInfos', []) if x['licenseId'] != 'LicenseRef-ICC-Profile-2015']
    infos.append({'licenseId': 'LicenseRef-ICC-Profile-2015', 'name': 'ICC profile redistribution terms', 'extractedText': icc,
                  'comment': 'Source-only original sRGB2014.icc notice from upstream testimages/LICENSE.txt; not an application runtime profile'})
    sbom['hasExtractedLicensingInfos'] = infos
    sbom_path.write_text(json.dumps(sbom, ensure_ascii=False, indent=2) + '\n')
    hashes = root / 'docs/compliance/THIRD_PARTY_ARTIFACTS.sha256'
    lines = [line for line in hashes.read_text().splitlines() if not any(' *' + p in line for p in paths)]
    lines += [digest(root / p) + ' *' + p for p in paths]
    hashes.write_text('\n'.join(lines) + '\n')
    print('Updated JPEG notices, SPDX packages/files/relationships and %d artifact hashes' % len(paths))


if __name__ == '__main__':
    update()
