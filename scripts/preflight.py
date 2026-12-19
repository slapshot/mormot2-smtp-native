#!/usr/bin/env python3
from pathlib import Path
import re
import subprocess
import sys
import urllib.parse

ROOT = Path(__file__).resolve().parents[1]
NATIVE_CASES = (
    ("Smtp tests", (
        ("Fragmentation", 95),
        ("Invalid replies", 32),
        ("Limits", 134),
        ("Start tls states", 26),
        ("Acceptance boundary", 122),
        ("Failures", 25),
        ("Mime validation", 13),
        ("Endpoint validation", 14),
    )),
    ("Smtp wire fixture tests", (
        ("Fragmented greeting and multiline", 4),
        ("Bad line", 4),
        ("Oversize", 4),
        ("Eof mid reply", 4),
        ("Slow drip global budget", 5),
        ("Timeout", 4),
    )),
    ("Smtp wire process tests", (
        ("Fragmented greeting and multiline", 10),
        ("Bad line", 10),
        ("Oversize", 10),
        ("Eof mid reply", 10),
        ("Slow drip global budget", 11),
        ("Timeout", 10),
    )),
    ("Smtp client contract tests", (
        ("Send accepted matrix", 155),
        ("Send outcome matrix", 175),
        ("Auth reject no fallback", 14),
        ("Auth only matrix", 30),
        ("Auth only missing capability", 10),
        ("Probe matrix", 18),
        ("Missing start tls no cleartext", 7),
        ("Missing auth capability", 7),
        ("Auth plain long sasl", 34),
        ("Invalid mime pre connect", 10),
        ("Dns policy mismatch pre connect", 9),
        ("Client one shot", 24),
        ("Options validation pre connect", 83),
        ("Upgrade failure no fallback", 14),
        ("Auth challenge limit", 7),
        ("Greeting transport faults", 26),
    )),
)

def check(ok, message):
    if not ok:
        raise SystemExit(message)

def native_log(path):
    log = re.sub(r'\x1b\[[0-?]*[ -/]*[@-~]', '', Path(path).read_text(errors='replace'))
    success = '! All tests passed successfully.'
    records = []
    for line in log.splitlines():
        line = line.strip()
        if line.startswith(('- ', 'Total failed:')):
            records.append(line.partition('  ')[0])
        elif line.startswith('Total assertions failed for all test suits:'):
            records.append(' '.join(line.split()))
        elif line.startswith('!'):
            check(line == success, f'Native failure: {line}')
            records.append(line)
    expected = []
    total = 0
    for case, methods in NATIVE_CASES:
        for method, count in methods:
            word = 'assertion' if count == 1 else 'assertions'
            expected.append(f'- {method}: {count:,} {word} passed')
        subtotal = sum(count for _, count in methods)
        expected.append(f'Total failed: 0 / {subtotal:,} - {case} PASSED')
        total += subtotal
    expected.extend((f'Total assertions failed for all test suits: 0 / {total:,}', success))
    for index, expectation in enumerate(expected):
        actual = records[index] if index < len(records) else '(missing)'
        check(actual == expectation, f'Expected native result {expectation!r}, got {actual!r}')
    check(len(records) == len(expected), 'Extra native result records')
    print('===== NATIVE COMPLETENESS PASS =====')

if len(sys.argv) == 3 and sys.argv[1] == '--native-log':
    native_log(Path(sys.argv[2]))
else:
    check(len(sys.argv) == 1, 'Usage: preflight.py [--native-log FILE]')
    units = sorted((ROOT/'src').glob('*.pas'))
    expected = {'mormot.ext.smtp.'+n+'.pas' for n in ('channel','channel.mormot','client','dns','endpoint','mime','reply','session')}
    check({p.name for p in units} == expected, 'Unexpected unit inventory')
    forbidden = re.compile(r'/home/|native\.smtp\.', re.I)
    for path in [*units, *(ROOT/'labs').rglob('*.pas'), *(ROOT/'labs').rglob('*.py')]:
        data = path.read_text(encoding='utf-8')
        check(not forbidden.search(data), f'Local path or legacy namespace in {path.name}')
        if path in units:
            check(not re.search(r'\bmormot\.(?:db|orm|rest|soa)\.', data, re.I), f'Unexpected dependency in {path.name}')
            check(re.search(r'^unit\s+'+re.escape(path.stem)+r'\s*;', data, re.M | re.I), f'Unit/file mismatch: {path.name}')
            for clause in re.findall(r'\buses\s+([^;]+);', data, re.I):
                for name in clause.split(','):
                    name = name.strip().lower()
                    check(name in ('sysutils','classes') or name.startswith(('mormot.core.','mormot.net.','mormot.lib.','mormot.ext.smtp.')), f'Unexpected uses dependency in {path.name}: {name}')
        if path.suffix == '.py':
            compile(data, str(path), 'exec')
    subprocess.run(['bash','-n',str(ROOT/'scripts/gate.sh')],check=True)
    for path in [*ROOT.glob('*.md'), *(ROOT/'docs').rglob('*.md')]:
        for match in re.finditer(r'\]\(([^)]+)\)',path.read_text(encoding='utf-8')):
            target = match.group(1).split('#',1)[0]
            if not target or urllib.parse.urlsplit(target).scheme:
                continue
            resolved = (path.parent/urllib.parse.unquote(target)).resolve()
            check(resolved.is_relative_to(ROOT) and resolved.exists(), f'Broken local link in {path.name}: {target}')
    print('===== SOURCE PREFLIGHT PASS =====')
