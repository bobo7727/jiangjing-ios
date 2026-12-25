import importlib.util
import json
import os
import re
import stat
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('capture_screenshots', ROOT / 'scripts/capture_screenshots.py')
shots = importlib.util.module_from_spec(spec)
spec.loader.exec_module(shots)


def runtime(version, names, available=True, system='iOS'):
    identifier = f"com.apple.CoreSimulator.SimRuntime.{system}-{version.replace('.', '-')}"
    return {'identifier': identifier, 'version': version, 'isAvailable': available,
            'supportedDeviceTypes': [{'name': n, 'identifier': 'type.' + n} for n in names]}


RUNTIMES = [
    runtime('18.5', ['iPhone SE (3rd generation)', 'iPhone 16', 'iPad (A16)']),
    runtime('26.10', ['iPhone SE (3rd generation)', 'iPhone 17', 'iPad (A16)']),
    runtime('26.4', ['iPhone SE (3rd generation)', 'iPhone 17', 'iPad (A16)']),
    runtime('27.0', ['iPhone 17'], available=False),
    runtime('26.5', ['iPhone 17'], system='tvOS'),
]

FAKE_XCRUN = '''#!/bin/sh
shift
echo "simctl $*" >> "$FAKE_LOG"
case "$1" in
  list) cat "$FAKE_RUNTIMES" ;;
  create) echo "UDID-$2" ;;
  io) for target; do :; done; echo png > "$target" ;;
esac
'''
FAKE_XCODEBUILD = '''#!/bin/sh
echo "xcodebuild $*" >> "$FAKE_LOG"
if [ "$1" = build-for-testing ]; then
  app=build/ScreenshotDerivedData/Build/Products/Debug-iphonesimulator/JiangJing.app
  mkdir -p "$app" && echo ..screenshotPicture.. > "$app/JiangJing"
  exit 0
fi
for argument; do case "$argument" in id=*) udid=${argument#id=} ;; esac; done
cd "build/screenshots-work/$udid" || exit 1
for page in $(grep -o '[0-9]-[a-z-]*' pages.json); do
  [ "$page" = "$FAKE_SKIP" ] && continue
  : > "$page.request"
  while [ -e "$page.request" ]; do sleep 0.01; done
done
'''


class ScreenshotScriptTests(unittest.TestCase):
    def test_wanted_model_wins_over_newest_runtime(self):
        self.assertEqual(shots.choose_device(RUNTIMES, ['iPhone SE (3rd generation)', 'iPhone 17'])[2],
                         'iPhone SE (3rd generation), iOS 26.10')
        self.assertEqual(shots.choose_device(RUNTIMES, ['iPhone 13 mini', 'iPhone 17'])[2], 'iPhone 17, iOS 26.10')
        with self.assertRaises(SystemExit):
            shots.choose_device(RUNTIMES, ['iPhone 4'])

    def test_plan_covers_the_requested_pictures(self):
        plan = {shots.pass_name(p[0], p[1], p[3]): p[4] for p in shots.PASSES}
        for name in ('iphone-small-en', 'iphone-en', 'ipad-en', 'iphone-zh-Hans'):
            self.assertEqual(plan[name], shots.PAGES)
        self.assertEqual(plan['iphone-small-en-large-text'], shots.CAMERA + shots.PURCHASE)
        for name in ('iphone-small-zh-Hans', 'iphone-small-zh-Hant'):
            self.assertEqual(plan[name], shots.NARROW)
        test = (ROOT / 'JiangJingTests/ScreenshotTests.swift').read_text(encoding='utf-8')
        for page in shots.PAGES + shots.NARROW:
            self.assertIn(f'"{page}"', test)

    def run_with_fake_tools(self, **extra):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        root = Path(scratch.name)
        tools = root / 'bin'
        tools.mkdir()
        for name, text in (('xcrun', FAKE_XCRUN), ('xcodebuild', FAKE_XCODEBUILD)):
            (tools / name).write_text(text)
            (tools / name).chmod(stat.S_IRWXU)
        (root / 'runtimes.json').write_text(json.dumps({'runtimes': RUNTIMES}))
        environment = dict(PATH=f"{tools}{os.pathsep}{os.environ['PATH']}", FAKE_LOG=str(root / 'calls.txt'),
                           FAKE_RUNTIMES=str(root / 'runtimes.json'), **extra)
        derived = root / 'build/ScreenshotDerivedData'
        with mock.patch.dict(os.environ, environment), mock.patch('builtins.print') as output, \
                mock.patch.multiple(shots, POLL_SECONDS=0.01, ROOT=root, OUTPUT=root / 'build/screenshots',
                                    WORK=root / 'build/screenshots-work', DERIVED=derived,
                                    APP=derived / 'Build/Products/Debug-iphonesimulator/JiangJing.app'):
            status = shots.main()
        printed = '\n'.join(' '.join(map(str, call.args)) for call in output.call_args_list)
        return status, root, (root / 'calls.txt').read_text(), printed

    def test_dry_run_builds_once_and_takes_every_picture(self):
        status, root, calls, _ = self.run_with_fake_tools()
        self.assertEqual(status, 0)
        self.assertEqual(calls.count('xcodebuild build-for-testing'), 1)
        self.assertEqual(calls.count('xcodebuild test-without-building'), len(shots.PASSES))
        self.assertEqual(calls.count('simctl boot '), 3)
        self.assertEqual(calls.count('simctl delete'), 3)
        self.assertIn('-testLanguage zh-Hans -testRegion CN', calls)
        self.assertEqual(calls.count('content_size accessibility-extra-large'), 1)
        self.assertEqual(len(list((root / 'build/screenshots').rglob('*.png'))), sum(len(p[4]) for p in shots.PASSES))

    def test_dry_run_reports_a_missing_page_and_still_takes_the_rest(self):
        status, root, calls, printed = self.run_with_fake_tools(FAKE_SKIP='6-support')
        self.assertEqual(status, 1)
        self.assertIn('ipad-en: 6-support.png is missing', printed)
        self.assertTrue((root / 'build/screenshots/ipad-en/7-purchase.png').is_file())
        self.assertEqual(calls.count('simctl delete'), 3)


class ScreenshotSafetyTests(unittest.TestCase):
    MARKER = 'screenshotPicture'

    def test_picture_and_its_hooks_exist_only_in_debug(self):
        found = 0
        for source in sorted((ROOT / 'JiangJing').rglob('*.swift')):
            text = source.read_text(encoding='utf-8')
            found += self.MARKER in text
            release = re.sub(r'^[ \t]*#if DEBUG\n.*?^[ \t]*#endif', '', text, flags=re.M | re.S)
            self.assertNotRegex(release, r'(?i)screenshot|ControlFrames\.self', source.name)
        self.assertGreater(found, 0)
        for script in ('verify-app.py', 'capture_screenshots.py'):
            self.assertIn(f"b'{self.MARKER}'", (ROOT / 'scripts' / script).read_text(encoding='utf-8'))

    def test_only_debug_builds_define_debug(self):
        project = (ROOT / 'JiangJing.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
        blocks = re.findall(r'isa = XCBuildConfiguration;.*?name = "?(\w+)"?;', project, re.S)
        self.assertEqual(sorted(set(blocks)), ['Debug', 'Release'])
        for body, name in re.findall(r'isa = XCBuildConfiguration;(.*?)name = "?(\w+)"?;', project, re.S):
            if name == 'Release':
                self.assertNotIn('DEBUG;', body)
                self.assertNotIn('"DEBUG=1"', body)
        self.assertNotIn('SWIFT_ACTIVE_COMPILATION_CONDITIONS', (ROOT / 'project.yml').read_text(encoding='utf-8'))

    def test_workflow_is_manual_separate_and_short_lived(self):
        workflows = ROOT / '.github/workflows'
        text = (workflows / 'screenshots.yml').read_text(encoding='utf-8')
        triggers = text.split('\non:\n')[1].split('\npermissions:')[0]
        self.assertEqual(triggers.strip(), 'workflow_dispatch:\n  push:\n    tags: ["screenshots/*"]')
        self.assertNotIn('secrets', text.split('\nname:')[1])
        self.assertNotIn('environment:', text)
        self.assertIn('timeout-minutes: 30', text)
        self.assertIn('retention-days: 7', text)
        for action in re.findall(r'uses:\s*(\S+)', text):
            self.assertRegex(action, r'@[0-9a-f]{40}$')
        for other in ('ci.yml', 'ios-testflight.yml'):
            self.assertNotIn('screenshots', (workflows / other).read_text(encoding='utf-8'))


if __name__ == '__main__':
    unittest.main()
