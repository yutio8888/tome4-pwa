"""Build the finite WebGL 2 program library from the engine's GLSL normalizer.

The host probe and the Wasm game use the same source manifest and stage pair.
Only the ES-specific interface and the handful of older GLSL expressions
below need lowering. No driver binaries, external compiler or runtime eval.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DIRECTORIES = (
    'game/modules/tome/data/gfx/shaders',
    'game/engines/default/modules/boot/data/gfx/shaders',
    'game/engines/default/data/gfx/shaders',
)
SUFFIXES = {'.lua', '.frag', '.vert'}
# Submit these in order while the menu is being displayed. Less common effects
# remain lazy. In particular don't queue expensive volumetric effects at boot.
WARM = (
    'water', 'tree', 'fireball', 'shield', 'boneshield', 'runicshield',
    'lightningshield', 'shadowfire', 'circular_flames', 'firearcs',
    'rotatingshield', 'awesomeaura', 'crystalineaura', 'tentacles', 'invis_edge',
    'weather_vapours',
)


def files(root=ROOT):
    """Only code under the three built-in shader directories is eligible."""
    def walk(path):
        if path.is_symlink():
            raise ValueError(f'Linked shader input: {path}')
        if path.is_dir():
            for item in sorted(path.iterdir()):
                if not item.name.startswith('.'):
                    yield from walk(item)
        elif path.suffix in SUFFIXES and path.is_file():
            yield path.relative_to(root).as_posix()

    root = root.resolve()
    for name in DIRECTORIES:
        path = root / name
        if path.resolve() != path or not path.is_dir():
            raise ValueError(f'Missing or linked shader directory: {path}')
        yield from walk(path)


def lower(source, stage, name):
    """Map the v5 compiler interface onto the existing WebGL vertex stream."""
    header = ('#version 300 es\nprecision highp float;\nprecision highp int;\n'
              'precision highp sampler2D;\nprecision highp sampler3D;\n')
    source = re.sub(r'^#(?:version|line)\b[^\n]*\n', '', source, flags=re.M)

    def uniforms(block):
        # Each member retains its logical name. Wasm supplies draw-local values
        # by name, including the built-in MVP and target extent.
        fields = re.sub(r'layout\(offset = \d+\) ', 'uniform ', block[1])
        return fields.strip()

    source = re.sub(r'layout\(std140, [^)]+\) uniform \w+ \{([^}]+)\};', uniforms, source)
    source = re.sub(r'layout\(set = \d+, binding = \d+\) ', '', source)
    varying = 'out' if stage == 'vert' else 'in'
    source = re.sub(r'layout\(location = \d+\) (?=' + varying + r' )', '', source)
    if stage == 'vert':
        source = source.replace('location = 1) in vec4 _tome_vertexTexCoord0',
                                'location = 2) in vec4 _tome_vertexTexCoord0')
        source = source.replace('location = 2) in vec4 _tome_vertexColor',
                                'location = 1) in vec4 _tome_vertexColor')
        # The browser stores row zero at the top. Match the built-in program,
        # including canonical [0,1] depth. The final canvas blit flips once.
        source, count = re.subn(r'\}\s*$', '    gl_Position.y = -gl_Position.y;\n'
                                '    gl_Position.z = 2.0 * gl_Position.z - gl_Position.w;\n}\n', source)
        if count != 1:
            raise ValueError(f'Missing normalized vertex wrapper in {name}')
    elif name in ('water', 'main_fbo/underwater', 'main_fbo/wobbling'):
        # ES global initializers must be constant. Evaluate time at the use site.
        source, count = re.subn(r'float time = (tick / \d+\.0);', r'#define time (\1)', source)
        if count != 1:
            raise ValueError(f'Unexpected time initializer in {name}')
    elif name == 'cloud_anim':
        source = source.replace('tick / 500 +', 'tick / 500.0 +').replace('1 + r.', '1.0 + r.')
        source = source.replace(')) / 2)', ')) / 2.0)')
    elif name == 'invis_edge':
        source = source.replace('tick/1000 +', 'tick/1000.0 +')
    elif name == 'spinningwinds2':
        source = source.replace('someDelta < 10 && someDelta > -10', 'someDelta < 10.0 && someDelta > -10.0')
        source = source.replace('result.depth = -10;', 'result.depth = -10.0;')
        source = re.sub(r'(\d+\.0 \* )i\b', r'\1float(i)', source)
    if 'layout(set =' in source or 'layout(offset =' in source or 'layout(std140' in source:
        raise ValueError(f'Unsupported shader layout in {name}')
    return header + source


def programs(probe, tmp):
    for rel in files():
        if not rel.endswith('.frag'):
            continue
        path = ROOT / rel
        folder = next(d for d in DIRECTORIES if rel.startswith(d + '/'))
        name = path.relative_to(ROOT / folder).with_suffix('').as_posix()
        # Only map/default declares a vertex program in its Lua descriptor.
        # The two standalone vertex samples are not the matching game stages.
        if name == 'map/default':
            command = [probe, 'compiler-input-pair', path.with_suffix('.vert'), 'lua-inline.vert']
        else:
            command = [probe, 'compiler-input', 'frag']
        result = subprocess.check_output([*command, path, 'lua-inline.frag', tmp], text=True)
        info = json.loads(result)
        if info.get('status') != 'normalized' or info.get('normalizer_version') != 5:
            raise ValueError(f'Unexpected normalizer result for {rel}: {info}')
        vertex, fragment = (lower((tmp / ('normalized.' + stage)).read_text(), stage, name)
                            for stage in ('vert', 'frag'))
        label = ('', 'boot/', 'engine/')[DIRECTORIES.index(folder)] + name
        yield info['normalized_artifact_hash'], label, vertex, fragment


def generate(output):
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as work:
        tmp = Path(work)
        probe = tmp / 'shader-probe'
        subprocess.run(['cc', '-std=c11', '-O2', '-Isrc', 'tools/renderer-shader-profile/shader_profile_probe.c',
                        'src/renderer/shader.c', 'src/renderer/shader_manifest.c',
                        'src/renderer/shader_normalizer.c', '-o', probe], cwd=ROOT, check=True)
        table = {}
        for key, name, vertex, fragment in programs(probe, tmp):
            item = table.setdefault(key, (name, vertex, fragment))
            if item[1:] != (vertex, fragment):
                raise ValueError(f'Conflicting normalized program {name}')
    if not set(WARM).issubset(name for name, _, _ in table.values()):
        raise ValueError('Missing startup shader')
    items = sorted(table.items(), key=lambda entry: WARM.index(entry[1][0])
                   if entry[1][0] in WARM else len(WARM))
    lines = ['/* Generated by web/shaders.py. */', 'static const shader_source shader_sources[] = {']
    for key, (name, vertex, fragment) in items:
        lines.append('    { UINT64_C(0x' + key + '), ' + json.dumps(name) + ',')
        for stage in (vertex, fragment):
            stage = stage.replace('#version 300 es\n', '#version 300 es\n// ToME ' + name + '\n', 1)
            lines.extend('      ' + json.dumps(line) for line in stage.splitlines(keepends=True))
            lines[-1] += ','
        lines.append('    },')
    lines.extend(['};', f'#define WARM_COUNT {len(WARM)}u', ''])
    output.write_text('\n'.join(lines))
    print(f'WebGL 2: {len(items)} distinct game programs')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    generate(parser.parse_args().output)
