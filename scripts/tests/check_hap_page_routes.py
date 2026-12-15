#!/usr/bin/env python3
"""Check the effective page profile in a built HAP against the public routes."""
import argparse
import io
import json
from pathlib import Path
import zipfile


ROOT = Path(__file__).resolve().parents[2]
PUBLISHED_BUNDLE = 'com.example.remotedesktop'
PUBLISHED_VENDOR = 'example'
PROFILE_DIR = 'resources/base/profile/'


def source_routes(sync_debug=False):
    source = ROOT / 'entry/src/main/resources/base/profile/main_pages.json'
    profile = ROOT / 'entry/src/debug-preview/resources/base/profile/debug_main_pages.json'
    published = json.loads(source.read_text(encoding='utf-8'))['src']
    if not published or len(published) != len(set(published)) or any(
            not (ROOT / 'entry/src/main/ets' / (route + '.ets')).is_file() for route in published):
        raise ValueError('The published route list contains a missing or duplicate route')
    expected = {'src': published}
    if sync_debug:
        profile.parent.mkdir(parents=True, exist_ok=True)
        profile.write_text(json.dumps(expected, indent=2) + '\n', encoding='utf-8')
    if json.loads(profile.read_text(encoding='utf-8')) != expected:
        raise ValueError('The debug profile differs from the public routes. Use --sync-debug.')
    return published


def verify(hap, mode, published, *, report=True):
    with zipfile.ZipFile(hap) as bundle:
        module = json.loads(bundle.read('module.json'))
        if (module['app']['bundleName'], module['app']['vendor']) != (PUBLISHED_BUNDLE, PUBLISHED_VENDOR):
            raise ValueError('Packaged application identity differs from the signed historical release')
        name = 'debug_main_pages' if mode == 'debug' else 'main_pages'
        if module['module']['pages'] != '$profile:' + name:
            raise ValueError('Unexpected active ' + mode + ' route profile')
        expected = published
        actual = json.loads(bundle.read(PROFILE_DIR + name + '.json'))['src']
        if actual != expected:
            raise ValueError('The active HAP routes differ from the intended list')
        if mode == 'release' and PROFILE_DIR + 'debug_main_pages.json' in bundle.namelist():
            raise ValueError('The debug route resource reached a Release HAP')
        if json.loads(bundle.read(PROFILE_DIR + 'main_pages.json'))['src'] != published:
            raise ValueError('Packaged base routes differ from source')
        if report:
            print(f'{mode} routes PASS: {len(actual)} pages, profile={name}, ' +
                  f'bundle={module["app"]["bundleName"]}, vendor={module["app"]["vendor"]}')


def self_test():
    def fixture(active, include_debug, bundle=PUBLISHED_BUNDLE, extra=False):
        data = io.BytesIO()
        with zipfile.ZipFile(data, 'w') as z:
            z.writestr('module.json', json.dumps({'module': {'pages': '$profile:' + active},
                       'app': {'bundleName': bundle, 'vendor': PUBLISHED_VENDOR}}))
            z.writestr(PROFILE_DIR + 'main_pages.json', json.dumps({'src': ['pages/Home']}))
            if include_debug:
                z.writestr(PROFILE_DIR + 'debug_main_pages.json', json.dumps({'src': ['pages/Home'] + (['pages/Extra'] if extra else [])}))
        data.seek(0)
        return data
    baseline = ['pages/Home']
    verify(fixture('main_pages', False), 'release', baseline, report=False)
    verify(fixture('debug_main_pages', True), 'debug', baseline, report=False)
    try:
        verify(fixture('debug_main_pages', True, extra=True), 'debug', baseline, report=False)
    except ValueError:
        pass
    else:
        raise AssertionError('Unexpected Debug route was accepted')
    for wrong in (fixture('debug_main_pages', True), fixture('main_pages', True),
                  fixture('main_pages', False, 'other.application')):
        try:
            verify(wrong, 'release', baseline, report=False)
        except ValueError:
            continue
        raise AssertionError('Invalid Release identity or Debug profile was accepted')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('hap', type=Path, nargs='?')
    parser.add_argument('--self-test', action='store_true')
    parser.add_argument('--sync-debug', action='store_true', help='regenerate the Debug-only profile from the public list')
    parser.add_argument('--mode', choices=('debug', 'release'))
    args = parser.parse_args()
    if bool(args.hap) != bool(args.mode):
        parser.error('--mode and a HAP path must be supplied together')
    if args.self_test:
        self_test()
    published = source_routes(args.sync_debug)
    if args.hap:
        verify(args.hap, args.mode, published)
    else:
        print(f'Source page profiles PASS: {len(published)} public pages, identical Debug routes')
