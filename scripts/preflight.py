#!/usr/bin/env python3
from pathlib import Path
import re
import subprocess
import sys
import urllib.parse

ROOT = Path(__file__).resolve().parents[1]
def check(ok, message):
    if not ok:
        raise SystemExit(message)

if len(sys.argv) == 3 and sys.argv[1] == '--native-log':
    log = re.sub(r'\x1b\[[0-?]*[ -/]*[@-~]', '', Path(sys.argv[2]).read_text(errors='replace'))
    total = re.search(r'Total assertions failed for all test suits:\s*0\s*/\s*([\d,]+)', log, re.I)
    check(total and int(total.group(1).replace(',', '')) >= 459, 'Native historical assertion floor not proved')
    check('All tests passed successfully' in log, 'Native suite did not report success')
    print('===== NATIVE COMPLETENESS PASS =====')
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
