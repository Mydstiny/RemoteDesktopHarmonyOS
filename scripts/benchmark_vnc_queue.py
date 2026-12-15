#!/usr/bin/env python3
"""Measure actual queue copies with a synthetic delayed consumer, independently of a device."""
import argparse
import hashlib
import json
from pathlib import Path
import platform
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CPP = ROOT / 'entry/src/main/cpp'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--compiler', default='/usr/bin/c++')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    sources = [ROOT / 'scripts/tests/vnc_raw_queue_benchmark.cpp', CPP / 'vnc/vnc_raw_frame_queue.cpp', CPP / 'vnc/vnc_media_types.cpp']
    with tempfile.TemporaryDirectory(prefix='vnc-queue-benchmark-') as directory:
        binary = Path(directory) / 'benchmark'
        subprocess.run([args.compiler, '-std=c++17', '-O2', '-DRDP_TESTS_ONLY=1', '-I'+str(CPP),
                        *map(str, sources), '-pthread', '-o', str(binary)], check=True, timeout=60)
        trials = []
        for _ in range(3):
            result = subprocess.run([str(binary)], check=True, capture_output=True, text=True, timeout=30)
            trials.append([json.loads(line) for line in result.stdout.splitlines()])
    evidence = {'schema': 1, 'scope': 'HOST_SYNTHETIC_QUEUE_MEASUREMENT_ONLY',
                'hostArchitecture': platform.machine(), 'hostOS': platform.system(),
                'compiler': subprocess.check_output([args.compiler, '--version'], text=True).splitlines()[0],
                'sourceHashes': {p.relative_to(ROOT).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in sources},
                'trials': trials,
                'boundaries': ['10ms artificial synchronous consumer; no network/codec/GPU or display measurement',
                               'Input snapshots differ from consumer calls; every skipped presentation is counted',
                               'All input framebuffer states are complete; CopyRect/Tight decoding remains ordered',
                               'CPU snapshot ownership only; decoder framebuffer and GPU allocations are excluded',
                               'No end-to-end latency, real-device speedup or experience acceptance claim']}
    args.output.write_text(json.dumps(evidence, indent=2)+'\n')
    print(json.dumps({'status': 'PASS', 'trialCount': len(trials), 'sizesPerTrial': len(trials[0]),
                      'scope': evidence['scope']}))


if __name__ == '__main__':
    main()
