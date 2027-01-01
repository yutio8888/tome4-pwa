#!/usr/bin/env python3
"""Optional WebKitGTK smoke test. Use a virtual display and a fresh, isolated browser profile."""
import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import time

import gi
gi.require_version('WebKit2', '4.1')
gi.require_version('Gtk', '3.0')
from gi.repository import GLib, Gtk, WebKit2 as Web

ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / 'build/web'
HERO = '枫林北风'


@contextmanager
def source(mode, profile=None):
    if mode == 'standalone':
        yield (BUILD / 'ToME4-1.7.6-OpenArt.html').as_uri()
        return
    site = BUILD / ('pixels' if mode == 'pixels' else 'site')
    if mode == 'pwa':
        site = shutil.copytree(site, profile / 'site')
    args = [sys.executable, '-B', str(ROOT / 'web/serve.py'), '--site', str(site), '--port', '0']
    with subprocess.Popen(args, stdout=subprocess.PIPE, text=True) as server:
        try:
            url = server.stdout.readline().strip()
            if not url:
                raise RuntimeError('The local game server did not start')
            yield url
        finally:
            server.terminate()


def pause(ms):
    loop = GLib.MainLoop()
    GLib.timeout_add(ms, loop.quit)
    loop.run()


def request(start, finish, *args):
    """Run a single asynchronous WebKit operation while the GTK event loop continues."""
    loop = GLib.MainLoop()
    results = []

    def done(view, result):
        results.append(result)
        loop.quit()

    start(*args, None, done)
    timer = GLib.timeout_add_seconds(25, loop.quit)
    loop.run()
    if not results:
        raise TimeoutError(start)
    GLib.source_remove(timer)
    return finish(results[0])


class Game:
    def __init__(self, mode, profile=None):
        self.out = BUILD / 'tests' / ('webkit-file' if mode == 'standalone' else 'webkit')
        self.out.mkdir(parents=True, exist_ok=True)
        self.window = Gtk.Window()
        self.window.set_default_size(*((884, 430) if mode in ('pinch', 'pwa') else (1280, 800)))
        if profile:
            manager = Web.WebsiteDataManager(base_data_directory=str(profile / 'data'),
                                             base_cache_directory=str(profile / 'cache'))
            context = Web.WebContext.new_with_website_data_manager(manager)
        else:
            context = Web.WebContext.new_ephemeral()
        self.view = Web.WebView.new_with_context(context)
        settings = self.view.get_settings()
        settings.set_enable_webgl(True)
        settings.set_hardware_acceleration_policy(Web.HardwareAccelerationPolicy.ALWAYS)
        self.view.get_user_content_manager().add_script(Web.UserScript.new(r"""
            window.testLog = [];
            const record = console.log.bind(console);
            console.log = (...args) => {
                const line = args.join(' ');
                if (/Lua Error:|\[COROUTINE\] error|TEST FAIL|INVALID_|Actor:move.*枫林北风|LEVEL_FIRST_FRAME|done loading module|QA gfx |Tileset: /.test(line))
                    testLog.push(line);
                record(...args);
            };
            addEventListener('error', e => testLog.push('ERROR: ' + e.message));
        """, Web.UserContentInjectedFrames.TOP_FRAME, Web.UserScriptInjectionTime.START))
        self.window.add(self.view)
        self.window.show_all()
        self.view.grab_focus()

    def js(self, expression):
        result = request(self.view.evaluate_javascript, self.view.evaluate_javascript_finish,
                         f'JSON.stringify({expression})', -1, None, None)
        if not result.is_undefined():
            return json.loads(result.to_string())

    def wait(self, expression):
        until = time.monotonic() + 25
        while time.monotonic() < until:
            pause(140)
            if self.js(expression):
                return
        raise TimeoutError(expression)

    def screen(self, name):
        pause(350)
        img = request(self.view.get_snapshot, self.view.get_snapshot_finish,
                      Web.SnapshotRegion.VISIBLE, Web.SnapshotOptions.NONE)
        img.write_to_png(str(self.out / (name + '.png')))
        if name != 'failure':
            self.check_log()

    def check_log(self):
        errors = self.js(r"testLog.filter(s => /ERROR:|Lua Error:|\[COROUTINE\] error|TEST FAIL|INVALID_/.test(s))")
        assert not errors, errors

    def key(self, key):
        self.js(f"pressGameKey('{key}')")
        pause(360)

    def click(self, x, y):
        # SDL3 listens to pointer events on the canvas.
        self.js("""(() => {
            const r = canvas.getBoundingClientRect();
            for (const type of ['pointermove','pointerdown','pointerup']) {
                canvas.dispatchEvent(new PointerEvent(type, {
                    pointerId:1, pointerType:'mouse', isPrimary:true, view:window,
                    bubbles:true, cancelable:true, button:0, buttons:type==='pointerdown'?1:0,
                    clientX:r.x+r.width*%d/1280, clientY:r.y+r.height*%d/800
                }));
            }
        })()""" % (x, y))
        pause(340)

    def pixels(self):
        self.wait("/^(Exit |Failed: )/.test(document.title)")
        assert self.js('document.title') == 'Exit 0'
        red, blue = [255, 0, 0, 255], [0, 0, 255, 255]
        assert self.js('Module.offscreen') == [red, blue]
        assert self.js('Module.presented') == [red, red]
        self.check_log()

    def effects(self):
        self.wait("typeof running !== 'undefined' && running && scene === 0")
        self.js("""(() => {
            const ctx = new OfflineAudioContext(2, 44100, 44100);
            effects.context = ctx;
            (async () => {
                let count = 0;
                for (const cue of effects.clips.keys()) {
                    const buffer = await effects.sample(cue);
                    if (buffer.duration <= 0 || buffer.duration > 20 ||
                        !buffer.getChannelData(0).some(v => Math.abs(v) > 0.0001))
                        throw new Error(cue);
                    count++;
                }
                const player = ctx.createBufferSource();
                player.buffer = await effects.sample('actions/coins');
                player.connect(ctx.destination);
                player.start();
                const rendered = await ctx.startRendering();
                if (!rendered.getChannelData(0).some(v => Math.abs(v) > 0.0001))
                    throw new Error('Silent output');
                window.testAudio = count;
            })().catch(e => window.testAudio = String(e));
        })()""")
        self.wait('window.testAudio !== undefined')
        result = self.js('window.testAudio')
        assert result == 202, result
        print(result, 'procedural effects')
        self.check_log()

    def move(self):
        before = self.js('testLog.length')
        for key in ('ArrowRight', 'ArrowDown', 'ArrowUp', 'ArrowLeft'):
            self.key(key)
            for line in self.js(f'testLog.slice({before})'):
                match = re.search(r'Actor:move.*枫林北风\s+move from\s+(\d+)\s+(\d+)\s+to\s+(\d+)\s+(\d+)', line)
                if match and match.groups()[:2] != match.groups()[2:]:
                    return match.groups()
        raise AssertionError('No available movement')

    def import_packages(self, paths):
        def choose(view, request):
            request.select_files(paths)
            return True

        menu = "typeof running !== 'undefined' && running && scene === 0 && !saves.pending"
        self.wait(menu)
        self.view.connect('run-file-chooser', choose)
        self.js("(addons.open(), byId('addon-select').click())")
        self.wait(f"addons.selected.length === {len(paths)}")
        self.js("byId('addon-confirm').click()")
        self.wait('!addons.busy')
        assert self.js('addons.installed.length') == len(paths), self.js("byId('addon-result').textContent")
        self.js("byId('addon-restart').click()")
        pause(650)
        self.wait(menu)
        assert self.js('!addons.safe && addons.started.size') == len(paths), self.js('addons.failure')

    def graphics(self, folder):
        # Use the same generated content as the Playwright suite. WebKit's
        # ephemeral profile may explicitly reject IndexedDB Blob storage.
        script = "require('./web/tests/graphics.cjs').fixtures(process.argv[1], false)"
        subprocess.run(['node', '-e', script, str(folder)], check=True, cwd=ROOT)
        self.import_packages([str(folder / name) for name in ('tome-gfx.team', 'tome-tileprobe.teaa')])
        self.key('Enter')
        self.wait("testLog.some(s => /done loading module.*Age of Ascendancy/.test(s))")
        for message in ('QA gfx shockbolt', 'Tileset: shockbolt'):
            assert self.js(f"testLog.some(s => s.includes('{message}'))")
        self.check_log()

    def music(self, folder):
        package = folder / 'tome-music.team'
        script = ("const sample=require('./web/tests/music.cjs').fixture('tome-music.team', true);"
                  "require('node:fs').writeFileSync(process.argv[1],sample.buffer)")
        subprocess.run(['node', '-e', script, str(package)], check=True, cwd=ROOT)
        self.import_packages([str(package)])
        assert self.js("!byId('music').hidden && !music.enabled && !effects.enabled")
        assert self.js("music.wanted.has('The saga begins.ogg')")
        self.js("byId('music').click()")
        self.wait("music.error || music.playing.size")
        assert not self.js("music.error"), self.js("music.error")
        self.js("window.meter = music.context.createAnalyser()")
        self.js("music.output.connect(meter)")
        self.wait("""(() => {
            const samples = new Float32Array(meter.fftSize);
            meter.getFloatTimeDomainData(samples);
            return samples.some(x => Math.abs(x) > 0.00001);
        })()""")
        self.js("music.output.disconnect(meter)")
        print('Music output verified:', 'worker' if self.js("!!music.worker") else 'buffered')
        self.window.hide()
        self.wait("document.hidden && music.context.state === 'suspended'")
        self.window.show_all()
        self.view.grab_focus()
        self.wait("!document.hidden && music.context.state === 'running'")
        self.js("byId('music').click()")
        self.wait("!music.enabled && !music.playing.size")
        self.check_log()

    def update(self, site):
        sys.path.insert(0, str(ROOT / 'web'))
        import package

        def publish():
            # Keep the game identical, change just the installed page shell.
            css = site / 'style.css'
            css.write_text(css.read_text() + '\n/* new release */\n')
            page = site / 'index.html'
            html = package.versioned_page(site, page.read_text())
            page.write_text(html)
            (site / 'offline-worker.js').write_text(package.offline_worker(site))
            return re.search(r'data-revision="([a-f0-9]{10})"', html)[1]

        menu = "typeof running !== 'undefined' && running && scene === 0 && !saves.pending && addons.reachedMenu"
        self.wait(menu)
        self.js("byId('files').click()")
        self.wait("!byId('cache-game').disabled")
        self.js("byId('cache-game').click()")
        self.wait("navigator.serviceWorker.controller && byId('cache-game').dataset.installed === 'true'")
        self.wait("!byId('check-update').disabled")
        old = self.js("byId('revision').textContent")
        # Leave the archive open and background the actual web view. Showing
        # it again must trigger a check without reloading over the dialog.
        self.window.hide()
        self.wait('document.hidden')
        first = publish()
        self.window.show_all()
        self.view.grab_focus()
        self.wait('!document.hidden')
        self.wait("byId('check-update').textContent === '立即更新'")
        pause(2200)
        assert self.js("byId('archive').open && byId('revision').textContent") == old
        self.js("byId('archive').close()")
        self.wait(menu + f" && byId('revision').textContent === '{first}'")
        self.wait("!byId('check-update').disabled")
        second = publish()
        self.js("window.dispatchEvent(new Event('online'))")
        self.wait(menu + f" && byId('revision').textContent === '{second}'")
        third = publish()
        self.view.reload()
        self.wait(menu + f" && byId('revision').textContent === '{third}'")
        assert len({old, first, second, third}) == 4
        self.check_log()

    def pinch(self):
        self.wait("typeof running !== 'undefined' && running && scene === 0 && touch")
        pause(480)

        def tap(x, y):
            self.js("""(() => {
                for (const type of ['pointerdown','pointerup'])
                    canvas.dispatchEvent(new PointerEvent(type, {
                        pointerType:'touch', pointerId:7, isPrimary:true, bubbles:true, cancelable:true,
                        clientX:%d, clientY:%d, button:0, buttons:type==='pointerdown' ? 1 : 0
                    }));
            })()""" % (x, y))
            pause(350)

        tap(402, 116)
        self.wait("testLog.some(s => /done loading module.*Age of Ascendancy/.test(s))")
        pause(810)
        for point in ((810, 384), (79, 97), (318, 95), (79, 169), (318, 132), (817, 389), (181, 84)):
            tap(*point)
        self.wait("document.activeElement.id === 'ime'")
        self.js("""(() => {
            ime.value='Pinch';
            ime.dispatchEvent(new InputEvent('input', {bubbles:true, inputType:'insertText', data:ime.value}));
        })()""")
        pause(350)
        tap(840, 44)
        tap(796, 382)
        self.wait("testLog.some(s => /LEVEL_FIRST_FRAME zone=trollmire/.test(s))")
        pause(740)
        for point in ((61, 75), (116, 387), (808, 387), (697, 345)):
            tap(*point)
        self.wait('scene === 2')
        self.screen('pinch-start')
        script = Path(__file__).with_name('pinch.cjs').read_text()
        self.js("(() => {\n" + script + "\npinch().then(r => window.zoomTest=r, e => window.zoomTest=String(e)); })()")
        self.wait('!!window.zoomTest')
        result = self.js('window.zoomTest')
        assert isinstance(result, dict) and len(result) == 4, result
        print('Map zoom', result)
        self.screen('pinch-end')
        tap(852, 30)
        tap(385, 123)
        self.wait("scene === 1 && toolsInMenu && !tools.open")
        tap(380, 238)
        self.wait("effects.enabled")
        self.check_log()

    def play(self):
        self.wait("typeof running !== 'undefined' && running && scene === 0")
        self.screen('01-menu')
        self.key('Enter')
        self.wait("testLog.some(s => /done loading module.*Age of Ascendancy/.test(s))")
        pause(750)
        for point in ((175, 232), (455, 232), (176, 282), (470, 257), (239, 145)):
            self.click(*point)
        self.wait("document.activeElement.id === 'ime'")
        self.js(f"""(() => {{
            ime.value={json.dumps(HERO)};
            ime.dispatchEvent(new InputEvent('input', {{bubbles:true, inputType:'insertText', data:ime.value}}));
        }})()""")
        self.screen('03-name')
        self.click(178, 674)
        self.wait("testLog.some(s => /LEVEL_FIRST_FRAME zone=trollmire/.test(s))")
        pause(700)
        self.key('Escape')
        self.key('Enter')
        self.wait('scene === 2')
        self.screen('05-map')
        position = self.move()[2:]
        self.js("document.getElementById('save').click()")
        self.wait('!saves.pending && saves.lastSave && !saves.failure')
        self.screen('06-saved')
        slots = ['u_' + HERO.encode().hex()]
        assert self.js('Characters.list(Module.FS)') == slots
        self.view.reload()
        self.wait("typeof running !== 'undefined' && running && scene === 0")
        assert self.js('Characters.list(Module.FS)') == slots
        self.screen('07-menu')
        self.key('Enter')
        self.wait('scene === 2')
        self.screen('08-reload')
        assert self.move()[:2] == position, 'Position changed on reload'
        self.check_log()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', nargs='?', choices=('site', 'standalone', 'pixels', 'effects', 'pinch', 'gfx', 'music', 'pwa'), default='site')
    mode = parser.parse_args().mode
    with TemporaryDirectory() as tmp:
        check(mode, Path(tmp) if mode in ('gfx', 'music', 'pwa') else None)


def check(mode, profile):
    game = Game(mode, profile)
    try:
        with source(mode, profile) as url:
            game.view.load_uri(url + '?debug=1' + ('&touch=1' if mode in ('pinch', 'pwa') else ''))
            if mode == 'pixels':
                game.pixels()
            elif mode == 'effects':
                game.effects()
            elif mode == 'pinch':
                game.pinch()
            elif mode == 'gfx':
                game.graphics(profile)
            elif mode == 'music':
                game.music(profile)
            elif mode == 'pwa':
                game.update(profile / 'site')
            else:
                game.play()
            print('WebKitGTK', Web.get_major_version(), Web.get_minor_version(), mode, 'PASS')
    except Exception:
        game.screen('failure')
        raise
    finally:
        game.window.destroy()


if __name__ == '__main__':
    main()
