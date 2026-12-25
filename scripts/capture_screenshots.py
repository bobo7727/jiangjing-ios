#!/usr/bin/env python3
"""Photograph the app's real screens on Simulators. Needs a Mac with Xcode; run from the repository root.

Builds the Debug app and its tests once, then runs ScreenshotTests once per entry in PASSES. The test puts a
page on screen and leaves NAME.request in build/screenshots-work/UDID; this script takes a picture of the whole
Simulator screen (`simctl io screenshot`) and deletes the request, which tells the test to go on.

Pictures: build/screenshots/<device>-<language>[-large-text]/<page>.png. Logs: build/screenshots/logs.
"""
import json
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / 'build/screenshots'
WORK = ROOT / 'build/screenshots-work'
DERIVED = ROOT / 'build/ScreenshotDerivedData'
APP = DERIVED / 'Build/Products/Debug-iphonesimulator/JiangJing.app'
MARKER = b'screenshotPicture'

CAMERA = ['1-camera-full', '2-camera-short', '3-camera-purchased']
PURCHASE = ['7-purchase']
PAGES = CAMERA + ['4-frozen-photo', '5-label-editor', '6-support'] + PURCHASE
# Is the top row still readable in Chinese on the narrowest iPhone, also with a longer price?
NARROW = ['1-camera-full', '4-frozen-photo', '8-camera-long-price']

# First installed choice wins.
DEVICES = {
    'iphone-small': ['iPhone SE (3rd generation)', 'iPhone SE (2nd generation)', 'iPhone 13 mini', 'iPhone 17e',
                     'iPhone 16e'],
    'iphone': ['iPhone 17', 'iPhone 16', 'iPhone 15'],
    'ipad': ['iPad (A16)', 'iPad (10th generation)', 'iPad Air 11-inch (M3)', 'iPad Pro 11-inch (M4)'],
}
# (device, language, region, large text, pages). Passes of one device stay together: it boots once.
PASSES = [
    ('iphone-small', 'en', 'US', False, PAGES),
    ('iphone-small', 'en', 'US', True, CAMERA + PURCHASE),
    ('iphone-small', 'zh-Hans', 'CN', False, NARROW),
    ('iphone-small', 'zh-Hant', 'TW', False, NARROW),
    ('iphone', 'en', 'US', False, PAGES),
    ('iphone', 'zh-Hans', 'CN', False, PAGES),
    ('ipad', 'en', 'US', False, PAGES),
]
LARGE_TEXT = 'accessibility-extra-large'
POLL_SECONDS = 0.2
BUILD_SECONDS = 12 * 60
BOOT_SECONDS = 4 * 60
PASS_SECONDS = 5 * 60
TOTAL_SECONDS = 24 * 60  # the workflow step stops at 26 minutes


def pass_name(device, language, large):
    return f'{device}-{language}' + ('-large-text' if large else '')


def version_key(runtime):
    return [int(n) for n in re.findall(r'\d+', runtime['version'])]


def choose_device(runtimes, names):
    """(type identifier, runtime identifier, name) of the first wanted model, on the newest iOS that has it."""
    usable = sorted((r for r in runtimes if r.get('isAvailable') and r['identifier'].split('.')[-1].startswith('iOS-')),
                    key=version_key, reverse=True)
    for name in names:
        for runtime in usable:
            for kind in runtime.get('supportedDeviceTypes', []):
                if kind['name'] == name:
                    return kind['identifier'], runtime['identifier'], f"{name}, iOS {runtime['version']}"
    raise SystemExit(f'No Simulator available for any of {names}')


def simctl(*arguments, timeout=60, check=True):
    return subprocess.run(['xcrun', 'simctl', *arguments], check=check, timeout=timeout, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT).stdout


def xcodebuild(action, udid, *arguments):
    return ['xcodebuild', action, '-project', 'JiangJing.xcodeproj', '-scheme', 'JiangJing',
            '-destination', f'id={udid}', '-derivedDataPath', str(DERIVED), *arguments, 'CODE_SIGNING_ALLOWED=NO']


def show_errors(log):
    lines = log.read_text(encoding='utf-8', errors='replace').splitlines()
    picked = [line for line in lines if re.search(r'error:|XCTAssert|\*\* .*FAILED', line)] or lines[-30:]
    print('\n'.join(picked[-40:]), flush=True)


def take_requested(udid, exchange, folder):
    """Takes every requested picture. The request goes away last, even after a failure, so the test never hangs."""
    for request in sorted(exchange.glob('*.request')):
        target = folder / (request.stem + '.png')
        for _ in range(3):
            try:
                simctl('io', udid, 'screenshot', '--type=png', '--mask=ignored', str(target), timeout=30)
                break
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
                print(f'Retrying {target.name}: {error}', flush=True)
        request.unlink()


def run_pass(udid, device, language, region, large, pages, deadline):
    """Returns the problems found."""
    name = pass_name(device, language, large)
    exchange, folder, log = WORK / udid, OUTPUT / name, OUTPUT / 'logs' / f'{name}.log'
    shutil.rmtree(exchange, ignore_errors=True)
    exchange.mkdir(parents=True)
    folder.mkdir(parents=True, exist_ok=True)
    simctl('ui', udid, 'content_size', LARGE_TEXT if large else 'large')
    (exchange / 'pages.json').write_text(json.dumps({'language': language, 'largeText': large, 'pages': pages}))
    command = xcodebuild('test-without-building', udid, '-only-testing:JiangJingTests/ScreenshotTests',
                         '-parallel-testing-enabled', 'NO', '-testLanguage', language, '-testRegion', region)
    stop = min(deadline, time.monotonic() + PASS_SECONDS)
    problems = []
    with log.open('w', encoding='utf-8') as stream:
        process = subprocess.Popen(command, cwd=ROOT, stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT)
        while process.poll() is None:
            take_requested(udid, exchange, folder)
            if time.monotonic() > stop:
                process.kill()
                process.wait()
                problems.append(f'{name}: stopped, out of time')
                break
            time.sleep(POLL_SECONDS)
    if process.returncode and not problems:
        problems.append(f'{name}: the test failed')
    problems += [f'{name}: {page}.png is missing' for page in pages if not (folder / f'{page}.png').is_file()]
    if problems:
        show_errors(log)
    return problems


def build(udid):
    log = OUTPUT / 'logs/build.log'
    with log.open('w', encoding='utf-8') as stream:
        result = subprocess.run(xcodebuild('build-for-testing', udid), cwd=ROOT, stdin=subprocess.DEVNULL,
                                stdout=stream, stderr=subprocess.STDOUT, timeout=BUILD_SECONDS)
    if result.returncode:
        show_errors(log)
        raise SystemExit('The build failed')
    # Shows that the marker verify-app.py looks for in release builds really is visible in a build that has it.
    if not any(MARKER in path.read_bytes() for path in APP.rglob('*') if path.is_file()):
        raise SystemExit('The Debug app lacks the screenshot marker, so the release check would prove nothing')


def main():
    deadline = time.monotonic() + TOTAL_SECONDS
    for folder in (OUTPUT, WORK):
        shutil.rmtree(folder, ignore_errors=True)
    (OUTPUT / 'logs').mkdir(parents=True)
    runtimes = json.loads(simctl('list', 'runtimes', '-j'))['runtimes']
    problems, created, models = [], {}, []
    try:
        for device, names in DEVICES.items():
            kind, runtime, label = choose_device(runtimes, names)
            created[device] = simctl('create', f'screenshots-{device}', kind, runtime, timeout=120).split()[-1]
            models.append(f'{device}: {label}')
            print(models[-1], flush=True)
        (OUTPUT / 'devices.txt').write_text('\n'.join(models) + '\n', encoding='utf-8')
        build(created[PASSES[0][0]])
        for device, udid in created.items():
            passes = [p for p in PASSES if p[0] == device]
            try:
                simctl('boot', udid, timeout=BOOT_SECONDS)
                simctl('bootstatus', udid, timeout=BOOT_SECONDS)
                for entry in passes:
                    name = pass_name(*entry[:2], entry[3])
                    if time.monotonic() > deadline:
                        problems.append(f'{name}: skipped, out of time')
                        continue
                    started = time.monotonic()
                    problems += run_pass(udid, *entry, deadline)
                    print(f'{name}: {time.monotonic() - started:.0f} s', flush=True)
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
                problems.append(f'{device}: {error} {error.output or ""}'.strip())
            finally:
                try:
                    simctl('shutdown', udid, check=False)
                except subprocess.TimeoutExpired:
                    print(f'{device} did not shut down in time', flush=True)
    finally:
        for udid in created.values():
            try:
                simctl('delete', udid, check=False)
            except subprocess.TimeoutExpired:
                print(f'{udid} was not deleted', flush=True)
    for problem in problems:
        print('FAIL:', problem)
    print(f"{len(list(OUTPUT.rglob('*.png')))} pictures in {OUTPUT.relative_to(ROOT)}")
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
