#!/usr/bin/env python3
"""Verify pinned FFmpeg archives and refuse modified extracted source caches."""
import argparse
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import tarfile

VERSION = '8.1.2'
GIT_COMMIT = '38b88335f99e76ed89ff3c93f877fdefce736c13'
RELEASE_SHA256 = '464beb5e7bf0c311e68b45ae2f04e9cc2af88851abb4082231742a74d97b524c'
GIT_SHA256 = '2ae7e42343cfffb811d15cfe98b6d005f082595fcdf034d30a4ff90cfed9f9c6'


def digest(data):
    return hashlib.sha256(data).hexdigest()


def tree_digest(files):
    return digest(''.join(name + '\0' + value + '\n' for name, value in sorted(files.items())).encode())


def prepare(archive, expected, output_root, flavor):
    # Hash and extract from the same bounded immutable byte string.
    if archive.stat().st_size > 64 * 1024 * 1024:
        raise ValueError('source archive exceeds budget')
    raw = archive.read_bytes()
    if digest(raw) != expected:
        raise ValueError('pinned source archive checksum mismatch')
    destination = output_root / ('verified-' + expected)
    output_root.mkdir(parents=True, exist_ok=True)
    if destination.is_symlink() or (destination.exists() and not destination.is_dir()):
        raise ValueError('source cache must be a real directory')
    created = not destination.exists()
    if created:
        destination.mkdir()
    expected_files = {}
    total = 0
    with tarfile.open(fileobj=io.BytesIO(raw)) as source:
        members = source.getmembers()
        if len(members) > 50000:
            raise ValueError('source member budget exceeded')
        roots = {PurePosixPath(m.name).parts[0] for m in members}
        if len(roots) != 1:
            raise ValueError('source archive must have one root')
        for member in members:
            path = PurePosixPath(member.name)
            if path.is_absolute() or '..' in path.parts or not (member.isfile() or member.isdir()):
                raise ValueError('unsafe archive member')
            relative = PurePosixPath(*path.parts[1:])
            if not path.parts[1:]:
                continue
            target = destination.joinpath(*relative.parts)
            if member.isdir():
                if created:
                    target.mkdir(parents=True, exist_ok=True)
                continue
            if member.size > 32 * 1024 * 1024:
                raise ValueError('source member size budget exceeded')
            total += member.size
            if total > 512 * 1024 * 1024:
                raise ValueError('unpacked source exceeds budget')
            data = source.extractfile(member).read()
            name = str(relative)
            if name in expected_files:
                raise ValueError('duplicate source member')
            expected_files[name] = digest(data)
            if created:
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data)
                target.chmod(member.mode & 0o777)
    generated_version = 'VERSION' not in expected_files
    if generated_version:
        # A git archive is nested in the App checkout. VERSION prevents
        # ffbuild/version.sh from accidentally describing the App's parent git.
        version = (VERSION + '\n').encode()
        expected_files['VERSION'] = digest(version)
        if created:
            (destination / 'VERSION').write_bytes(version)
    actual_files = {}
    for path in destination.rglob('*'):
        if path.is_symlink():
            raise ValueError('extracted source contains a symlink')
        if path.is_file():
            actual_files[path.relative_to(destination).as_posix()] = digest(path.read_bytes())
    if actual_files != expected_files:
        raise ValueError('extracted source differs from the pinned archive; cache was not overwritten')
    if (destination / 'RELEASE').read_text().strip() != VERSION:
        raise ValueError('source RELEASE does not match pinned version')
    metadata = {'schema': 1, 'version': VERSION, 'sourceFlavor': flavor,
                'archiveSha256': expected, 'gitCommit': GIT_COMMIT if flavor == 'official-git' else None,
                'sourceTreeSha256': tree_digest(expected_files), 'sourceFiles': len(expected_files),
                'generatedVersionFile': generated_version,
                'licenseSha256': {name: expected_files[name] for name in ['LICENSE.md', 'COPYING.LGPLv2.1']}}
    destination.with_suffix('.json').write_text(json.dumps(metadata, indent=2) + '\n')
    return destination


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--release-archive', type=Path, required=True)
    parser.add_argument('--git-archive', type=Path, required=True)
    parser.add_argument('--output-root', type=Path, required=True)
    args = parser.parse_args()
    if args.release_archive.exists():
        selected, expected, flavor = args.release_archive, RELEASE_SHA256, 'official-release'
    elif args.git_archive.exists():
        selected, expected, flavor = args.git_archive, GIT_SHA256, 'official-git'
    else:
        parser.error('a pinned release or official git archive is required')
    print(prepare(selected, expected, args.output_root, flavor).as_posix())


if __name__ == '__main__':
    main()
