#!/usr/bin/env python3
"""Alternate fixed-baseline/current ZRLE CPU measurements; never use a device or screen."""
import argparse
import hashlib
import json
import platform
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CPP = ROOT / 'entry/src/main/cpp'


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline', required=True, help='Fixed pre-optimization commit')
    parser.add_argument('--openssl-prefix', type=Path, required=True)
    parser.add_argument('--workspace', type=Path)
    parser.add_argument('--rounds', type=int, default=3)
    parser.add_argument('--frames', type=int, default=3)
    parser.add_argument('--cxx', default='/usr/bin/c++')
    args = parser.parse_args()
    if not 2 <= args.rounds <= 10 or not 1 <= args.frames <= 20:
        parser.error('rounds must be2..10 and frames1..20')
    workspace = args.workspace.resolve() if args.workspace else Path(tempfile.mkdtemp(prefix='vnc-pixels-benchmark-'))
    if workspace.is_relative_to(ROOT) or (args.workspace and workspace.exists() and any(workspace.iterdir())):
        parser.error('workspace must be an empty temporary directory outside the checkout')
    workspace.mkdir(parents=True, exist_ok=True)
    baseline = subprocess.check_output(['git', 'rev-parse', '--verify', args.baseline+'^{commit}'],
                                       cwd=ROOT, text=True).strip()
    path = 'entry/src/main/cpp/vnc/vnc_rfb_protocol.cpp'
    before = workspace / 'baseline_protocol.cpp'
    before.write_bytes(subprocess.check_output(['git', 'show', baseline+':'+path], cwd=ROOT))
    benchmark = ROOT / 'scripts/tests/vnc_pixels_benchmark.cpp'
    shared = [CPP / 'vnc/vnc_cursor_protocol.cpp', CPP / 'vnc/vnc_des.cpp']
    compiler = shutil.which(args.cxx)
    if not compiler:
        parser.error('compiler unavailable')
    flags = ['-std=c++17', '-O2', '-DNDEBUG', '-I'+str(CPP), '-I'+str(CPP / 'vnc'),
             '-I'+str(args.openssl_prefix / 'include')]
    commands = {}
    for name, protocol in [('baseline', before), ('current', CPP / 'vnc/vnc_rfb_protocol.cpp')]:
        command = [compiler, *flags, str(benchmark), str(protocol), *map(str, shared),
                   '-L'+str(args.openssl_prefix / 'lib'), '-lcrypto', '-lz', '-pthread', '-o', str(workspace/name)]
        subprocess.run(command, check=True, capture_output=True)
        commands[name] = command
    records = []
    for round_index in range(args.rounds):
        for width, height in [(1920, 1080), (2560, 1600), (3840, 2160)]:
            order = ['baseline', 'current'] if round_index % 2 == 0 else ['current', 'baseline']
            for name in order:
                output = subprocess.check_output([str(workspace/name), str(width), str(height), str(args.frames)],
                                                 text=True, timeout=120)
                for line in output.splitlines():
                    records.append(dict(json.loads(line), implementation=name, round=round_index))
    groups = {}
    for row in records:
        if row['warmup']:
            continue
        key = (row['width'], row['height'], row['depth'], row['bigEndian'])
        group = groups.setdefault(key, {'baseline': [], 'current': []})
        group[row['implementation']].append(row)
    summary = []
    for key, group in groups.items():
        checksums = {row['outputFnv64'] for rows in group.values() for row in rows}
        if len(checksums) != 1:
            raise RuntimeError('baseline/current output mismatch: '+str(key))
        summary.append(dict(zip(['width', 'height', 'depth', 'bigEndian'], key), outputFnv64=checksums.pop(),
                            measurements={name: {'samples': len(rows),
                                'tileMedianUs': statistics.median(row['tileUs'] for row in rows),
                                'inflateMedianUs': statistics.median(row['inflateUs'] for row in rows)}
                                for name, rows in group.items()}))
    # Exact argv may contain local paths; the raw report stays outside Git.
    report = {'schema': 1, 'baseline': baseline, 'platform': platform.platform(), 'machine': platform.machine(),
              'compiler': subprocess.check_output([compiler, '--version'], text=True), 'buildCommands': commands,
              'baselineProtocolSha256': sha(before), 'currentProtocolSha256': sha(CPP / 'vnc/vnc_rfb_protocol.cpp'),
              'sharedInputs': {str(p.relative_to(ROOT)): sha(p) for p in [benchmark, *shared,
                  CPP / 'vnc/vnc_rfb_protocol.h', CPP / 'vnc/vnc_cursor_protocol.h', CPP / 'vnc/vnc_pixel_rows.h']},
              'records': records, 'summary': summary,
              'limits': 'Synthetic raw ZRLE tiles, one persistent dictionary per process; CPU only. Not network, device, GPU, palette/RLE, quality, energy or end-to-end acceptance.'}
    target = workspace / 'report.json'
    target.write_text(json.dumps(report, indent=2)+'\n')
    print(json.dumps({'report': str(target), 'sha256': sha(target), 'cases': len(summary),
                      'records': len(records), 'outputsMatch': True}))


if __name__ == '__main__':
    main()
