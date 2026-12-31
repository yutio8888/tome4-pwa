"""Pinned, redistributable build inputs, independent of any ToME installation."""
import hashlib
import json
from pathlib import Path
import subprocess
import tarfile
import tempfile

import amber
import woodcut

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / 'build/deps/web/archive'
ART = woodcut.ART
ART_MANIFEST = ROOT / 'tools/open-art/asset_manifest.json'
FONT = 'game/engines/default/data/font/wqy-microhei.ttc'
ICONS = ('apple-touch-icon.png', 'icon-192.png', 'icon-512.png', 'maskable-512.png')
INPUTS = {
    woodcut.ARCHIVE: (
        'https://github.com/yutio8888/tome4-pwa/releases/download/open-art-woodcut-b-v1.4/',
        woodcut.SHA256),
    amber.ARCHIVE: (
        'https://github.com/yutio8888/tome4-pwa/releases/download/open-art-amber-v1/',
        amber.INDEX['sha256']),
    'open-art-v1.tar.gz': (
        'https://github.com/yutio8888/tome4-pwa/releases/download/open-art-v1/',
        'b7aad98d3da6a17afc57c0603e92c1d424e0e228a2a7ac29fef792f6a6f461a2'),
    'fonts-wqy-microhei_0.2.0-beta.orig.tar.gz': (
        'https://deb.debian.org/debian/pool/main/f/fonts-wqy-microhei/',
        '2802ac8023aa36a66ea6e7445854e3a078d377ffff42169341bd237871f7213e'),
}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def dependency(name):
    """Verify the download and every cache hit, before opening any archive."""
    base, expected = INPUTS[name]
    target = CACHE / name
    if not target.is_file():
        CACHE.mkdir(exist_ok=True, parents=True)
        with tempfile.TemporaryDirectory(dir=CACHE) as work:
            part = Path(work) / name
            subprocess.run(['curl', '--proto', '=https', '-fsSL', '--retry', '3',
                            '--connect-timeout', '20', '-o', part, base + name], check=True)
            if digest(part.read_bytes()) != expected:
                raise ValueError('Download checksum mismatch for ' + name)
            part.replace(target)
    if target.resolve() != target or digest(target.read_bytes()) != expected:
        raise ValueError('Remove invalid cached dependency ' + name)
    return target


def read_members(archive, names):
    """Read exactly the named regular files. Never unpack paths into the checkout."""
    result = {}
    with tarfile.open(archive, 'r:gz') as tar:
        for member in tar:
            if member.name not in names:
                continue
            if not member.isfile() or member.size > 8 * 1024 * 1024 or member.name in result:
                raise ValueError('Invalid media input: ' + member.name)
            result[member.name] = tar.extractfile(member).read()
    if names != result.keys():
        raise ValueError('Missing media: ' + str(names - result.keys()))
    return result


def open_art():
    approved = {'CC-BY-3.0', 'CC0-1.0', 'GPL-2.0-or-later',
                'GPL-3.0-only', 'GPL-3.0-or-later', 'OGA-BY-3.0'}
    manifest = json.loads(ART_MANIFEST.read_bytes())
    images = {}
    for item in manifest['assets']:
        path = item['output']
        if not path.endswith('.png'):
            continue
        if (not path.startswith(ART) or '..' in Path(path).parts or path in images or
                item['selected_license'] not in approved or not item['author']):
            raise ValueError('Unexpected Open Art record: ' + path)
        images[path] = item['output_sha256']
    if len(images) != 3424:
        raise ValueError('Unexpected Open Art image count')
    keys = set(images) | {'web/icons/' + name for name in ICONS}
    data = read_members(dependency('open-art-v1.tar.gz'), keys)
    icons = {name: data.pop('web/icons/' + name) for name in ICONS}
    for name, content in data.items():
        if digest(content) != images[name] or not content.startswith(b'\x89PNG\r\n\x1a\n'):
            raise ValueError('Modified Open Art tile: ' + name)
    # v1 stays independently verified. Overlay only the pinned Web edition,
    # never any untracked PNGs found near the source tree.
    for name, content in amber.read(dependency(amber.ARCHIVE)).items():
        amber.check_base(name, data.get(name))
        data[name] = content
    return data, icons


def font():
    archive = dependency('fonts-wqy-microhei_0.2.0-beta.orig.tar.gz')
    prefix = 'wqy-microhei/'
    notes = ['AUTHORS.txt', 'README.txt', 'LICENSE_Apache2.txt', 'LICENSE_GPLv3.txt']
    data = read_members(archive, {prefix + name for name in ['wqy-microhei.ttc', *notes]})
    ttc = data[prefix + 'wqy-microhei.ttc']
    if not ttc.startswith(b'ttcf'):
        raise ValueError('Invalid Micro Hei input')
    # The upstream release notes mix UTF-8 names and a Latin-1 copyright sign.
    notices = [data[prefix + name].replace(b'\xa9 200', '© 200'.encode()).decode('utf8', 'replace')
               for name in notes]
    return ttc, '\n\n'.join(notices).encode('utf8')


def collect(site):
    import ui
    base, icons = open_art()
    images, art_notices = woodcut.read(dependency(woodcut.ARCHIVE), base)
    for rel, name in woodcut.NOTICES.items():
        if (ROOT / rel).read_bytes() != art_notices[name]:
            raise ValueError('In-game credits differ from Woodcut release: ' + name)
        (site / name).write_bytes(art_notices[name])
    typeface, notices = font()
    for name, data in icons.items():
        (site / name).write_bytes(data)
    (site / 'crest.png').write_bytes(images[ART + 'object/artifact/fire_dragon_shield.png'])
    (site / 'wyrm.png').write_bytes(images[ART + 'npc/dragon_fire_fire_wyrm.png'])
    (site / 'COPYING-MEDIA.txt').write_bytes((ROOT / 'COPYING-MEDIA').read_bytes() + b'\n\n' + notices)
    images[FONT] = typeface
    for name, content in ui.render(typeface, images):
        if name in images:
            raise ValueError('Duplicate UI path: ' + name)
        images[name] = content
    return images


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--test-font', type=Path, required=True)
    parser.parse_args().test_font.write_bytes(font()[0])
