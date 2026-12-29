#!/usr/bin/env python3
"""Rebuild the local public source download without a checkout or built libraries."""
import filecmp
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import media
import package
import public


def verify():
    # Only execute a source archive generated from this checkout and checked
    # against its current game data. Never accept an arbitrary downloaded file.
    release = public.stage()
    bundles = [package.TITLE + suffix for suffix in ('.html', '-site.zip', '-pages.zip')]
    for name in bundles:
        if not (package.OUT / name).is_file():
            raise FileNotFoundError(f'Run web/package.py and web/public.py --pages first ({name})')
    tests = package.OUT / 'tests'
    tests.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=tests, prefix='rebuild-') as directory:
        src = Path(directory) / package.TITLE
        with tarfile.open(release / public.SOURCE) as archive:
            archive.extractall(directory, filter='data')

        # Reuse the SDK and pinned download archives only. deps.sh rechecks
        # every digest before rebuilding SDL and the other libraries.
        downloads = Path('build/deps/web/archive')
        (src / downloads).mkdir(parents=True)
        for lib in sorted({path.split('/')[0] for path in public.LIB_NOTICES}):
            name = downloads / (lib + '.tar.gz')
            shutil.copyfile(public.ROOT / name, src / name)
        for name in media.INPUTS:
            shutil.copyfile(media.dependency(name), src / downloads / name)
        subprocess.run(['bash', '-ec', '''
            if ! command -v emcc >/dev/null && [[ -f build/deps/web/env.sh ]]; then
                source build/deps/web/env.sh
            fi
            cd "$1"
            ./web/build.sh
            python3 -B web/package.py
            python3 -B web/public.py --pages
        ''', 'rebuild', src], cwd=public.ROOT, check=True)

        files = [*bundles, *(Path('site') / name for name in package.FILES),
                 release.with_suffix('.sha256').relative_to(package.OUT)]
        for name in files:
            if not filecmp.cmp(package.OUT / name, src / 'build/web' / name, shallow=False):
                raise ValueError(f'Rebuilt output differs: {name}')
        print(f'PASS {release.name} • {len(package.FILES)} site files, 3 bundles and public manifest identical')


if __name__ == '__main__':
    verify()
