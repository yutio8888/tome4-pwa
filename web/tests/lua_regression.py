#!/usr/bin/env python3
"""Run shared and Web Lua fixtures in fresh interpreters from a full checkout."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / 'build/web/tests/lua-regression'


def cases():
    for path in sorted((ROOT / 'tests').glob('*_test.lua')):
        yield [str(path.relative_to(ROOT))]
    for name in ('music', 'talents', 'perf_fastpaths_test', 'particle_lines', 'amber'):
        yield [f'web/tests/{name}.lua']
    # These fixtures also have explicit branches for Web save and map paths.
    for name in ('b156_snapshot', 'b158_map_z'):
        yield [f'tests/mobile_{name}_test.lua', 'browser']


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    summary = {}
    for runtime in ('lua5.1', 'luajit'):
        results = summary[runtime] = {}
        with tempfile.TemporaryDirectory(dir=OUTPUT) as home:
            env = dict(os.environ, HOME=home, PYTHONDONTWRITEBYTECODE='1')
            for command in cases():
                name = ' '.join(command)
                log = OUTPUT / (runtime + '-' + name.replace('/', '-').replace(' ', '-') + '.log')
                with log.open('wb') as stream:
                    try:
                        result = subprocess.run([runtime, *command], cwd=ROOT, env=env, timeout=120,
                                                stdout=stream, stderr=subprocess.STDOUT)
                        results[name] = result.returncode
                    except subprocess.TimeoutExpired:
                        results[name] = 'timeout'
                if results[name]:
                    print('FAIL', runtime, name, log, flush=True)
        print(runtime, f'{list(results.values()).count(0)}/{len(results)} passed', flush=True)
    (OUTPUT / 'results.json').write_text(json.dumps(summary, indent=2) + '\n', encoding='utf-8')
    return int(any(any(results.values()) for results in summary.values()))


if __name__ == '__main__':
    raise SystemExit(main())
