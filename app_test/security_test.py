"""Security boundary checks runnable without Flutter, Android, Pillow or NumPy."""
import importlib.util
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('apk_gate', ROOT / 'apk_gate.py')
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
A = '{http://schemas.android.com/apk/res/android}'


class SecurityTest(unittest.TestCase):
    def test_exported_activity_never_reads_foreign_extras_and_sanitizes_before_super(self):
        source = (ROOT / 'android_src/MainActivity.kt').read_text()
        self.assertNotRegex(source, r'\b(?:incoming|intent)\.(?:extras|get\w*Extra|hasExtra|action|data|categories)')
        create = source.split('override fun onCreate', 1)[1].split('override fun onNewIntent', 1)[0]
        self.assertLess(create.index('setIntent(safeIntent(intent))'), create.index('super.onCreate'))
        warm = source.split('override fun onNewIntent', 1)[1].split('override fun onStart', 1)[0]
        self.assertLess(warm.index('setIntent(safe)'), warm.index('super.onNewIntent(safe)'))
        for getter in ['getCachedEngineId', 'getCachedEngineGroupId', 'getDartEntrypointFunctionName',
                       'getDartEntrypointLibraryUri', 'getDartEntrypointArgs', 'getInitialRoute',
                       'getBackgroundMode', 'getFlutterShellArgs', 'shouldRestoreAndSaveState',
                       'shouldDestroyEngineWithHost']:
            self.assertIn('override fun ' + getter, source)
        self.assertIn('incoming.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY', source)

    def test_private_go_registration_and_no_public_commands(self):
        source = (ROOT / 'android_src/GoActivity.kt').read_text()
        self.assertIn('freshGo(', source)
        self.assertIn('.clear().commit()', source)
        self.assertIn('minutes in listOf(10, 25, 50)', source)
        build = (ROOT / 'build.sh').read_text()
        patch = next(p for p in re.findall(r"^perl -0777 -i -pe '(.+)'", build, re.M) if '.GoActivity' in p)
        text = '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application><activity android:name=".GoActivity" android:exported="true"/></application></manifest>'
        for _ in range(2):
            patched = subprocess.run([shutil.which('perl'), '-0777', '-pe', patch],
                                     input=text, text=True, capture_output=True, check=True).stdout
            activity, = ET.fromstring(patched).findall('application/activity')
            self.assertEqual(activity.get(A + 'exported'), 'false')
            self.assertEqual(activity.get(A + 'theme'), '@android:style/Theme.NoDisplay')
            self.assertEqual(list(activity), [])
            if _:
                self.assertEqual(text, patched)
            text = patched
        android = '\n'.join(p.read_text() for p in (ROOT / 'android_src').glob('*.kt'))
        self.assertNotIn('com.vkant.habit_tracker.GO', android)
        dart = (ROOT / 'app_src/main.dart').read_text()
        self.assertNotIn('getNotificationAppLaunchDetails', dart)
        self.assertNotIn('onDidReceiveNotificationResponse', dart)
        self.assertNotIn('payload:', dart)

    def test_single_task_patch_repairs_both_tag_forms_and_gate_refuses_other_modes(self):
        build = (ROOT / 'build.sh').read_text()
        patch = build.split('<<\'PY\'\n', 1)[1].split('\nPY', 1)[0]
        for name in ['.MainActivity', 'com.vkant.habit_tracker.MainActivity']:
            for end in ['/>', '></activity>']:
                text = f'<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application><activity android:name="{name}" android:launchMode="singleTop"{end}</application></manifest>'
                with tempfile.TemporaryDirectory() as tmp:
                    manifest = Path(tmp) / 'manifest.xml'
                    manifest.write_text(text)
                    for _ in range(2):
                        subprocess.run([sys.executable, '-c', patch, str(manifest)], check=True)
                        activity = ET.parse(manifest).find('application/activity')
                        self.assertEqual(activity.get(A + 'launchMode'), 'singleTask')
        tree = '''E: manifest
  E: application
    E: activity
      A: android:name(0x01010003)="com.vkant.habit_tracker.MainActivity"
      A: android:launchMode(0x0101001d)=2
      A: android:exported(0x01010010)=true
      E: intent-filter
        E: action
          A: android:name="android.intent.action.MAIN"
    E: activity
      A: android:name=".GoActivity"
      A: android:exported=false
'''
        gate.check_main(tree)
        for broken in [tree.replace(')=2', ')=1'), tree.replace('=true', '=false'), tree.replace('.MainActivity', '.Other')]:
            with self.assertRaises(ValueError):
                gate.check_main(broken)

    def test_blocker_gate_compares_every_attribute_and_source_api(self):
        root = ET.parse(ROOT / 'app_src/res/xml/shield.xml').getroot()
        values = {key.replace(A, 'android:'): value for key, value in root.attrib.items()}
        values.update({'android:accessibilityEventTypes': '0x20', 'android:accessibilityFeedbackType': '0x10',
                       'android:description': '@0x7f100000'})
        def tree(attrs):
            return 'E: accessibility-service\n' + '\n'.join(f'  A: {key}={value if value.startswith(("@", "0x")) or value in ("0", "100", "false", "true") else chr(34) + value + chr(34)}' for key, value in attrs.items())
        gate.check_shield(tree(values), '@0x7f100000')
        raw = tree(values).replace('=0x20', '=0x20 (Raw: "typeWindowStateChanged")')
        raw = raw.replace('=100', '=100 (Raw: "100")').replace('=false', '=(type 0x12)0x0')
        raw = raw.replace('=@0x7f100000', '=@0x7f100000 (Raw: "@string/shield_about")')
        gate.check_shield(raw, '@0x7f100000')
        gate.check_shield(raw.replace('android:', 'http://schemas.android.com/apk/res/android:'), '@0x7f100000')
        self.assertEqual(gate.attributes('  A: android:exported(0x01010010)=(type 0x12)0xffffffff'),
                         {'android:exported': 1})
        for key in values:
            missing = dict(values)
            del missing[key]
            with self.assertRaises(ValueError):
                gate.check_shield(tree(missing), '@0x7f100000')
        for key, value in [('android:canTakeScreenshot', 'true'), ('android:canPerformGestures', 'true'),
                           ('android:accessibilityEventTypes', '0x21'), ('android:accessibilityFlags', '0x2'),
                           ('android:notificationTimeout', '0'), ('android:packageNames', 'other.app'),
                           ('extra', 'true')]:
            expanded = dict(values, **{key: value})
            with self.assertRaises(ValueError):
                gate.check_shield(tree(expanded), '@0x7f100000')
        with self.assertRaises(ValueError):
            gate.check_shield(tree(values) + '\n  A: extra=true', '@0x7f100000')
        gate.check_source(ROOT)
        for api in ['setServiceInfo', 'event.text', 'getText', 'getSource', 'takeScreenshot', 'dispatchGesture', 'rootInActiveWindow']:
            with tempfile.TemporaryDirectory() as tmp:
                folder = Path(tmp) / 'android_src'
                folder.mkdir()
                (folder / 'bad.kt').write_text(api)
                with self.assertRaises(ValueError):
                    gate.check_source(Path(tmp))

    def test_deadlines_never_rearm_from_dart_and_dnd_restore_is_conditional(self):
        main = (ROOT / 'android_src/MainActivity.kt').read_text()
        guard = main.split('private fun checkGuard', 1)[1]
        self.assertNotIn('Quiet.set', guard)
        self.assertNotRegex(guard, r'Shield\.raise\(this,\s*until')
        quiet = (ROOT / 'android_src/Quiet.kt').read_text()
        self.assertIn('guardDeadline(until,', quiet)
        self.assertNotIn('RTC_WAKEUP', quiet)
        self.assertIn('AlarmManager.ELAPSED_REALTIME_WAKEUP', quiet)
        self.assertIn('manager(c).notificationPolicy == decode(applied)', quiet)
        self.assertIn('manager(c).currentInterruptionFilter == p.getInt("appliedFilter", -1)', quiet)
        self.assertIn('guardLeft(until,', quiet)
        shield = (ROOT / 'android_src/Shield.kt').read_text()
        self.assertIn('guardLeft(', shield)
        self.assertIn('guardDeadline(', shield)

    def test_public_sources_replace_personal_leftovers_only_on_opt_in(self):
        build = (ROOT / 'build.sh').read_text()
        block = '#' + build.split('# Replace all Dart sources', 1)[1].split('cp -r ../app_src/res/', 1)[0]
        bash = shutil.which('bash')
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for folder in ['app_src', 'personal', 'habit_tracker/lib']:
                (root / folder).mkdir(parents=True)
            (root / 'app_src/seed.dart').write_text('examples')
            (root / 'personal/seed.dart').write_text('private')
            (root / 'habit_tracker/lib/leftover.dart').write_text('private leftover')
            env = dict(os.environ)
            env.pop('PERSONAL', None)
            subprocess.run([bash, '-c', block], cwd=root / 'habit_tracker', env=env, check=True)
            self.assertEqual((root / 'habit_tracker/lib/seed.dart').read_text(), 'examples')
            self.assertFalse((root / 'habit_tracker/lib/leftover.dart').exists())
            subprocess.run([bash, '-c', block], cwd=root / 'habit_tracker', env=dict(env, PERSONAL='1'), check=True)
            self.assertEqual((root / 'habit_tracker/lib/seed.dart').read_text(), 'private')
        self.assertIn('PERSONAL BUILD: do not share', build)
        self.assertIn('../OneThing-personal.apk', build)

    def test_pinned_inputs_and_all_check_commands(self):
        build = (ROOT / 'build.sh').read_text()
        self.assertIn('cp ../locked/pubspec.yaml ../locked/pubspec.lock .', build)
        self.assertIn('flutter pub get --enforce-lockfile', build)
        self.assertNotIn('pub add', build)
        self.assertIn('flutter create --no-pub', build)
        self.assertIn('--fatal-infos --fatal-warnings', build)
        self.assertIn('python3 -m unittest discover', build)
        self.assertIn('python3 ../app_test/pacing_check.py', build)
        self.assertIn('K2JVMCompiler', build)
        self.assertIn('Deadline_checkKt', build)
        self.assertIn('Mood_checkKt', build)
        self.assertRegex((ROOT / 'Dockerfile').read_text(), r'(?m)^FROM [^ ]+@sha256:[0-9a-f]{64}$')
        manifest = (ROOT / 'locked/pubspec.yaml').read_text()
        lock = (ROOT / 'locked/pubspec.lock').read_text()
        for name in ['shared_preferences', 'timezone', 'flutter_local_notifications', 'cupertino_icons', 'flutter_lints']:
            version = re.search(rf'^  {name}: ([\d.]+)$', manifest, re.M)[1]
            package = re.search(rf'^  {name}:\n(.*?)(?=^  \w|\Z)', lock, re.M | re.S)[1]
            self.assertIn(f'version: "{version}"', package)

    def test_release_key_boundary_and_separate_offline_signer(self):
        release = (ROOT / 'release.sh').read_text()
        self.assertIn('git clone --no-local --no-checkout', release)
        self.assertIn('checkout --detach "$REV"', release)
        self.assertIn('[ ! -e "$TEMP/source/personal" ]', release)
        runs = [line for line in release.splitlines() if line.startswith('docker run')]
        self.assertEqual(len(runs), 2)
        self.assertNotIn('KEY_DIR', runs[0])
        self.assertNotIn('/root/.android', runs[0])
        self.assertIn('--network none', runs[1])
        self.assertIn('$KEY_DIR:/keys:ro', runs[1])
        self.assertIn('apksigner" verify', release)
        self.assertIn('sha256sum', release)
        # Refuse both the repository and a child, before asking Docker to do anything.
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            (repo / 'child').mkdir()
            subprocess.run(['git', 'init', str(repo)], check=True, capture_output=True)
            for folder in [repo, repo / 'child']:
                result = subprocess.run([shutil.which('bash'), (ROOT / 'release.sh').as_posix()], cwd=repo,
                                        env=dict(os.environ, KEY_DIR=folder.as_posix()), text=True, capture_output=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('KEY_DIR must be outside', result.stderr)

    def test_release_builds_committed_head_without_personal_files_then_signs_checked_artifact(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            repo, keys, binary = [root / name for name in ['repo', 'keys', 'bin']]
            for folder in [repo, keys, binary]:
                folder.mkdir()
            def git(*args):
                return subprocess.run(['git', '-c', 'core.autocrlf=false', *args], cwd=repo,
                                      check=True, text=True, capture_output=True).stdout.strip()
            git('init')
            (repo / '.gitignore').write_text('personal/\n*.apk\n')
            (repo / 'tracked.txt').write_text('committed')
            git('add', '.')
            git('-c', 'user.email=test@example.invalid', '-c', 'user.name=Test', 'commit', '-m', 'fixture')
            revision = git('rev-parse', 'HEAD')
            (repo / 'tracked.txt').write_text('uncommitted')
            (repo / 'personal').mkdir()
            (repo / 'personal/seed.dart').write_text('private')
            (keys / 'release.jks').write_text('fixture only')
            (keys / 'pass.txt').write_text('fixture only')
            # Exercise orchestration without a real image, APK or signing key.
            docker = binary / 'docker'
            docker.write_text('''#!/bin/sh
set -eu
if [ "$1" = build ]; then
  for context do :; done
  test ! -e "$context/personal"
  test "$(cat "$context/tracked.txt")" = committed
  test "$(git -C "$context" rev-parse HEAD)" = "$EXPECTED_REV"
  exit 0
fi
case "$*" in
  *"--network none"*)
    test "$SIGNATURE_OK" = 1
    for arg do
      case "$arg" in *:/out) out=${arg%:/out} ;; esac
    done
    test "$(cat "$out/checked.apk")" = checked
    printf signed > "$out/OneThing.apk"
    ;;
  *)
    for arg do
      case "$arg" in *:/w) source=${arg%:/w} ;; esac
    done
    test ! -e "$source/personal"
    printf checked > "$source/OneThing.apk"
    ;;
esac
''')
            docker.chmod(0o755)
            env = dict(os.environ, KEY_DIR=keys.as_posix(), EXPECTED_REV=revision, SIGNATURE_OK='1',
                       PATH=binary.as_posix() + os.pathsep + os.environ['PATH'])
            result = subprocess.run([shutil.which('bash'), (ROOT / 'release.sh').as_posix()],
                                    cwd=repo, env=env, text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((repo / 'OneThing.apk').read_text(), 'signed')
            # A signer failure must not replace an existing release artifact.
            result = subprocess.run([shutil.which('bash'), (ROOT / 'release.sh').as_posix()],
                                    cwd=repo, env=dict(env, SIGNATURE_OK='0'), text=True, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual((repo / 'OneThing.apk').read_text(), 'signed')


if __name__ == '__main__':
    unittest.main()
