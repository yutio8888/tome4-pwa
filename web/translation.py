"""Pin the GPL-3.0-or-later chn-mod release used by ToME 1.7.6 on Android."""
import hashlib
import io
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VERSION = '0.3.24'
PREFIX = 'bundled/tome-chn-mod/'
URL = f'https://github.com/yutio8888/tome4-chn-mod/releases/download/v{VERSION}/tome-chn-mod.teaa'
ARCHIVE_SHA256 = '6a4276834d026ba694a65127e6bd9b198cad13732bb1d03b0ea370134f3202f0'
# The corresponding-source tarball carries the exact runtime Lua files.
# Rebuild it offline without adding the binary ZIP to the source download.
LUA_SHA256 = 'd18321c57cd22b998aaf380d57d73100af95753a2caa0b644231e1a98aaa0834'


def archive(root):
    cache = root / 'build/deps/web/archive'
    path = cache / f'tome-chn-mod-{VERSION}.teaa'

    def checked(source):
        if source.resolve() != source or not source.is_file() or source.stat().st_size > 16 * 1024 * 1024:
            raise ValueError('Invalid chn-mod release file')
        data = source.read_bytes()
        if hashlib.sha256(data).hexdigest() != ARCHIVE_SHA256:
            raise ValueError('Unexpected chn-mod release SHA-256: ' + str(source))
        return data

    if path.exists() or path.is_symlink():
        return checked(path)
    cache.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=cache) as tmp:
        part = Path(tmp) / path.name
        subprocess.run(['curl', '--proto', '=https', '-fsSL', '--retry', '3',
                        '--connect-timeout', '20', '-o', part, URL], check=True)
        data = checked(part)
        part.replace(path)
        return data


def files(root=ROOT):
    folder = root / PREFIX
    scripts = {}
    if folder.exists():
        if folder.resolve() != folder or not folder.is_dir():
            raise ValueError('Invalid bundled translation directory')
        for path in folder.rglob('*.lua'):
            if path.resolve() != path or not path.is_file():
                raise ValueError('Invalid bundled translation file')
            scripts[path.relative_to(folder).as_posix()] = path.read_bytes()
    else:
        # Check the release before opening the ZIP. Never extract paths to disk.
        with zipfile.ZipFile(io.BytesIO(archive(root))) as release:
            for entry in release.infolist():
                name = entry.filename
                if entry.is_dir() or name == 'README.md' or name.startswith('tests/'):
                    continue
                if not re.fullmatch(r'(?:\w+/)*\w+\.lua', name, re.ASCII) or name in scripts:
                    raise ValueError('Unexpected chn-mod entry: ' + name)
                scripts[name] = release.read(entry)
    digest = hashlib.sha256()
    result = {}
    for name, data in sorted(scripts.items()):
        if b'\0' in data:
            raise ValueError('Binary translation file: ' + name)
        digest.update(name.encode() + b'\0' + data + b'\0')
        result[PREFIX + name] = data
    if digest.hexdigest() != LUA_SHA256:
        raise ValueError('Unexpected chn-mod Lua sources')
    return result
