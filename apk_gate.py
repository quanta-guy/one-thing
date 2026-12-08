"""Fail closed on the compiled blocker's complete attributes and launcher mode."""
from pathlib import Path
import re
import sys


def attributes(tree):
    result = {}
    for name, value in re.findall(r'^\s*A: ([^=]+)=(.+)$', tree, re.M):
        name = re.sub(r'\(0x[0-9a-fA-F]+\)$', '', name)
        name = name.replace('http://schemas.android.com/apk/res/android:', 'android:')
        if name in result:
            raise ValueError(f'duplicate attribute: {name}')
        value = re.sub(r' \(Raw: ".*"\)$', '', value.strip())
        if value.startswith('"'):
            value = value.split('"', 2)[1]
        else:
            typed = re.fullmatch(r'\(type (0x[0-9a-fA-F]+)\)(0x[0-9a-fA-F]+)', value)
            if typed and int(typed[1], 16) == 0x12:
                value = int(int(typed[2], 16) != 0)
            elif value in ('true', 'false'):
                value = int(value == 'true')
            elif not value.startswith('@'):
                value = re.sub(r'^\(type 0x[0-9a-fA-F]+\)', '', value)
                value = int(value, 0)
        result[name] = value
    return result


def check_shield(tree, description):
    if re.findall(r'^\s*E: ([^\s(]+)', tree, re.M) != ['accessibility-service']:
        raise ValueError('unexpected blocker element')
    expected = {
        'android:accessibilityEventTypes': 0x20,
        'android:accessibilityFeedbackType': 0x10,
        'android:notificationTimeout': 100,
        'android:packageNames': 'com.instagram.android,com.snapchat.android',
        'android:canRetrieveWindowContent': 0,
        'android:description': description,
    }
    actual = attributes(tree)
    if actual != expected:
        raise ValueError(f'unexpected blocker attributes: {actual!r}; expected {expected!r}')


def check_main(tree):
    activities = re.findall(r'^(\s*)E: activity\b[^\n]*\n(.*?)(?=^\1(?:E:|N:)|\Z)', tree, re.M | re.S)
    for _, body in activities:
        attrs = attributes(re.split(r'^\s*E:', body, maxsplit=1, flags=re.M)[0])
        if str(attrs.get('android:name', '')).endswith('.MainActivity'):
            if attrs.get('android:launchMode') != 2 or attrs.get('android:exported') != 1:
                raise ValueError('MainActivity must be exported and singleTask')
            return
    raise ValueError('MainActivity missing')


def check_source(root):
    forbidden = re.compile(r'setServiceInfo|event\.text|getText|getSource|takeScreenshot|dispatchGesture|rootInActiveWindow')
    for path in (root / 'android_src').rglob('*'):
        if path.is_file() and forbidden.search(path.read_text(encoding='utf-8')):
            raise ValueError(f'forbidden accessibility API in {path}')


if __name__ == '__main__':
    root = Path(__file__).resolve().parent
    check_source(root)
    if len(sys.argv) == 4:
        resources = Path(sys.argv[3]).read_text()
        resource = re.search(r'\b(0x[0-9a-fA-F]+) string/shield_about\b', resources)
        if not resource:
            raise ValueError('blocker description resource missing')
        check_shield(Path(sys.argv[2]).read_text(), '@' + resource[1])
        check_main(Path(sys.argv[1]).read_text())
        print('Compiled blocker and singleTask checks passed')
    elif len(sys.argv) != 1:
        raise SystemExit('Usage: apk_gate.py [manifest-tree shield-tree resources]')
