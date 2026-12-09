"""Fail closed: no accessibility service anywhere, and MainActivity stays singleTask."""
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
    forbidden = re.compile(r'AccessibilityService|accessibilityservice|takeScreenshot|dispatchGesture|rootInActiveWindow')
    for path in (root / 'android_src').rglob('*'):
        if path.is_file() and forbidden.search(path.read_text(encoding='utf-8')):
            raise ValueError(f'forbidden accessibility API in {path}')
    for path in (root / 'app_src' / 'res').rglob('*.xml'):
        if 'accessibility-service' in path.read_text(encoding='utf-8'):
            raise ValueError(f'accessibility service config in {path}')


if __name__ == '__main__':
    root = Path(__file__).resolve().parent
    check_source(root)
    if len(sys.argv) == 2:
        tree = Path(sys.argv[1]).read_text()
        if 'BIND_ACCESSIBILITY_SERVICE' in tree or 'accessibilityservice' in tree:
            raise ValueError('the APK declares an accessibility service')
        check_main(tree)
        print('No accessibility service; singleTask check passed')
    elif len(sys.argv) != 1:
        raise SystemExit('Usage: apk_gate.py [manifest-tree]')
