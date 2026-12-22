#!/usr/bin/env python3
"""Check resources used by every explicit localization call before building."""
import json
from pathlib import Path
import re
import subprocess

root = Path(__file__).resolve().parents[1]
source = root / 'Sources/Chime4BreakfastApp'
resources = {}
for language in ('en', 'zh-Hans'):
    path = source / f'Resources/{language}.lproj/Localizable.strings'
    resources[language] = json.loads(subprocess.check_output(
        ['plutil', '-convert', 'json', '-o', '-', str(path)]))
assert resources['en'].keys() == resources['zh-Hans'].keys(), 'Mismatched language keys'
used = set()
for path in source.rglob('*.swift'):
    used.update(re.findall(r'L10n\.(?:text|format)\("([^"\n]*)"', path.read_text()))
missing = used - resources['zh-Hans'].keys()
assert not missing, f'Missing localized keys: {missing}'
for key in used:
    assert resources['zh-Hans'][key].strip(), f'Empty translation: {key}'
    assert key.count('%@') == resources['zh-Hans'][key].count('%@'), f'Format mismatch: {key}'
print(f'PASS: {len(used)} source keys, {len(resources["zh-Hans"])} bilingual entries')
