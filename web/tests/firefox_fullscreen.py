#!/usr/bin/env python3
"""Firefox UI accelerators on a private Xvfb display, with a disposable profile.

Playwright sends events to page content. This check also exercises the real
browser window, system F11, fullscreen keyboard lock, and X11 key repeat.
Run smoke.cjs chromium first to create the test character. Use --dpr 1.25
for fractional scaling at 1080p or --dpr 2 for a 4K virtual screen.
"""
import argparse
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import threading
import time

from PIL import Image
from Xlib import X, XK, Xatom, display
from Xlib.ext import xtest

BUILD = Path(__file__).resolve().parents[2] / 'build/web'
SAVE = BUILD / 'tests/chromium/rowan.te4web'

# Only the loopback test page contains this observer. It imports a fixture
# and reports geometry. All fullscreen and menu input comes from XTest.
PROBE = """
<script>
const enter = setInterval(async () => {
  if (!running || scene !== 0 || saves.pending) return;
  clearInterval(enter);
  if (Characters.list(Module.FS).length) {
    focusGame();
    pressGameKey('Enter');
  } else {
    await restoreBackup(await (await fetch('/fixture')).blob());
    setInterval(() => { if (!saves.pending) location.reload(); }, 250);
  }
}, 250);
setInterval(() => {
  const b = byId('full').getBoundingClientRect();
  const r = canvas.getBoundingClientRect();
  const mode = document.fullscreenElement ? 'page' :
    matchMedia('(display-mode: fullscreen)').matches ? 'browser' : 'window';
  const data = {mode, scene, running, tools:tools.open && b.width > 0, focus:document.activeElement.id, density:devicePixelRatio,
    size:[canvas.width,canvas.height], actual:[r.x,r.y,r.width,r.height],
    viewport:[innerWidth,innerHeight], firefox:navigator.userAgent.split(' ').pop(),
    button:[mozInnerScreenX+b.x+b.width/2,mozInnerScreenY+b.y+b.height/2]};
  fetch('/state', {method:'POST',body:JSON.stringify(data)});
}, 120);
</script>"""


class Site(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        if self.path != '/state':
            return self.send_error(404)
        self.server.state = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        self.send_response(204)
        self.end_headers()

    def do_GET(self):
        if self.path == '/fixture':
            body = SAVE.read_bytes()
            mime = 'application/octet-stream'
        elif self.path.startswith('/?'):
            html = (BUILD / 'site/index.html').read_text()
            body = html.replace('</body>', PROBE + '</body>').encode()
            mime = 'text/html; charset=utf-8'
        else:
            return super().do_GET()
        self.send_response(200)
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def window_manager(width, height):
    # Xvfb alone doesn't implement _NET_WM_STATE_FULLSCREEN. Handle the
    # window manager protocol on an independent connection, like a desktop.
    d = display.Display()
    root, atom = d.screen().root, d.intern_atom
    # Some Xvfb builds enlarge the root window but keep the RandR output
    # and the XTest pointer confined to 1280x1024. Check before starting
    # Firefox, while the private X server has no other clients.
    xtest.fake_input(d, X.MotionNotify, x=width - 1, y=height - 1)
    pointer = root.query_pointer()
    if (pointer.root_x, pointer.root_y) != (width - 1, height - 1):
        modeline = subprocess.check_output(['cvt', str(width), str(height)], text=True)
        mode = shlex.split(modeline.split('Modeline', 1)[1])
        subprocess.run(['xrandr', '--newmode', *mode], check=True)
        subprocess.run(['xrandr', '--addmode', 'screen', mode[0]], check=True)
        subprocess.run(['xrandr', '--output', 'screen', '--mode', mode[0]], check=True)
    xtest.fake_input(d, X.MotionNotify, x=440, y=568)
    wm = root.create_window(-20, -20, 1, 1, 0, d.screen().root_depth)
    for window in (root, wm):
        window.change_property(atom('_NET_SUPPORTING_WM_CHECK'), Xatom.WINDOW, 32, [wm.id])
    wm.change_property(atom('_NET_WM_NAME'), atom('UTF8_STRING'), 8, b'Test WM')
    root.change_property(atom('_NET_SUPPORTED'), Xatom.ATOM, 32, [atom(k) for k in (
        '_NET_WM_STATE', '_NET_WM_STATE_FULLSCREEN', '_NET_ACTIVE_WINDOW', '_NET_WM_NAME')])
    root.change_attributes(event_mask=X.SubstructureRedirectMask | X.SubstructureNotifyMask)
    d.sync()
    saved = {}

    def monitor():
        while True:
            event = d.next_event()
            if event.type == X.MapRequest:
                w = event.window
                w.change_property(atom('WM_STATE'), atom('WM_STATE'), 32, [1, X.NONE])
                w.map()
                w.set_input_focus(X.RevertToParent, X.CurrentTime)
                root.change_property(atom('_NET_ACTIVE_WINDOW'), Xatom.WINDOW, 32, [w.id])
            elif event.type == X.ConfigureRequest:
                fields = ('x', 'y', 'width', 'height', 'border_width', 'sibling', 'stack_mode')
                event.window.configure(**{k: getattr(event, k) for i, k in enumerate(fields)
                                          if event.value_mask & (1 << i)})
            elif event.type == X.ClientMessage and event.client_type == atom('_NET_WM_STATE'):
                w, args = event.window, event.data[1]
                flag = atom('_NET_WM_STATE_FULLSCREEN')
                if flag not in args[1:3]:
                    continue
                full = args[0] == 1 or args[0] == 2 and w.id not in saved
                if full and w.id not in saved:
                    saved[w.id] = w.get_geometry()
                    w.change_property(atom('_NET_WM_STATE'), Xatom.ATOM, 32, [flag])
                    w.configure(x=0, y=0, width=width, height=height)
                elif not full and w.id in saved:
                    g = saved.pop(w.id)
                    w.change_property(atom('_NET_WM_STATE'), Xatom.ATOM, 32, [])
                    w.configure(x=g.x, y=g.y, width=g.width, height=g.height)
            d.flush()

    threading.Thread(target=monitor, daemon=True).start()


def check(server, browser, size, density, out):
    d = display.Display()
    root = d.screen().root
    steps = {}

    def key(symbol, seconds=0.07):
        code = d.keysym_to_keycode(XK.string_to_keysym(symbol))
        xtest.fake_input(d, X.KeyPress, code)
        d.sync()
        time.sleep(seconds)
        xtest.fake_input(d, X.KeyRelease, code)
        d.sync()

    def chord(modifier, symbol):
        code = d.keysym_to_keycode(XK.string_to_keysym(modifier))
        xtest.fake_input(d, X.KeyPress, code)
        key(symbol)
        xtest.fake_input(d, X.KeyRelease, code)
        d.sync()

    def button():
        chord('Control_L', 'comma')
        until = time.monotonic() + 5
        while not server.state.get('tools'):
            if time.monotonic() >= until:
                raise AssertionError(('Quick tools did not open', server.state))
            time.sleep(0.1)
        x, y = (round(n * density) for n in server.state['button'])
        xtest.fake_input(d, X.MotionNotify, x=x, y=y)
        pointer = root.query_pointer()
        if (pointer.root_x, pointer.root_y) != (x, y):
            raise AssertionError(('XTest pointer clipped', x, y, pointer.root_x, pointer.root_y))
        time.sleep(0.15)
        xtest.fake_input(d, X.ButtonPress, 1)
        xtest.fake_input(d, X.ButtonRelease, 1)
        xtest.fake_input(d, X.MotionNotify, x=440, y=568)
        d.sync()

    def expect(name, mode, scene):
        until = time.monotonic() + (45 if name == 'ready' else 8)
        stable = 0
        while time.monotonic() < until:
            if browser.poll() is not None:
                raise RuntimeError('Firefox exited')
            time.sleep(0.15)
            s = server.state
            if not s or not s['running'] or s['mode'] != mode or s['scene'] != scene or s['focus'] != 'canvas':
                stable = 0
                continue
            w, h = s['viewport']
            # The CSS rect can be fractional at 125%. Fullscreen must
            # match the physical screen exactly, including edge pixels.
            expected = [0, 0, w, h]
            actual = s['actual']
            pixels = [int(n*density + .5) for n in actual[2:]]
            if (s['density'] != density or s['size'] != pixels or
                    any(abs(a-b) > .5 for a, b in zip(actual, expected)) or
                    mode != 'window' and (tuple(pixels) != size or (w*density, h*density) != size)):
                stable = 0
                continue
            stable += 1
            if stable >= 4:
                break
        else:
            raise AssertionError((name, mode, scene, server.state))
        steps[name] = s
        print('PASS', name, s['firefox'], mode, scene, s['size'], flush=True)
        pixels = root.get_image(0, 0, *size, X.ZPixmap, 0xffffffff)
        Image.frombytes('RGB', size, pixels.data, 'raw', 'BGRX').save(out / (name + '.png'))

    expect('ready', 'window', 2)
    # Quest log uses Ctrl+Q. The game-only prefix must never quit Firefox.
    chord('grave', 'q')
    expect('shortcut-quests', 'window', 1)
    key('Escape')
    expect('shortcut-back', 'window', 2)
    # A real browser accelerator should prompt before closing. Cancelling
    # must leave a live engine, not just an open tab with an exit screen.
    chord('Control_L', 'w')
    time.sleep(0.7)
    key('Escape')
    expect('cancel-close', 'window', 2)
    key('i')
    expect('inventory', 'window', 1)
    key('Escape')
    expect('inventory-back', 'window', 2)
    key('F11')
    expect('F11', 'browser', 2)
    key('Escape')
    expect('menu', 'browser', 1)
    key('Escape')
    expect('back', 'browser', 2)
    key('F11')
    expect('restored', 'window', 2)
    button()
    expect('page', 'page', 2)
    for symbol in ('Escape', 'F9'):
        key(symbol)
        expect(symbol, 'page', 1)
        key(symbol)
        expect(symbol + '-back', 'page', 2)
    key('Escape', 1.8)
    expect('held', 'window', 1)
    key('Escape')
    expect('release', 'window', 2)
    button()
    expect('again', 'page', 2)
    key('F11')
    expect('exit', 'window', 2)
    (out / 'results.json').write_text(json.dumps(steps, indent=2) + '\n')
    d.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--dpr', type=float, choices=(1, 1.25, 2), default=1.0)
    parser.add_argument('--private-display', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    width, height = (3840, 2160) if args.dpr == 2 else (1920, 1080)
    if not SAVE.is_file():
        raise SystemExit('Run node web/tests/smoke.cjs chromium first.')
    if not args.private_display:
        subprocess.run(['xvfb-run', '-a', '-s', f'-screen 0 {width}x{height}x24 -nolisten tcp',
                        sys.executable, '-B', __file__, '--private-display', '--dpr', str(args.dpr)], check=True)
        return
    if 'xvfb-run.' not in os.environ.get('XAUTHORITY', ''):
        raise SystemExit('This test requires an isolated xvfb-run display.')
    suffix = '' if args.dpr == 1 else f'-{args.dpr:g}x'
    out = BUILD / 'tests' / ('firefox-fullscreen' + suffix)
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out) as tmp, ThreadingHTTPServer(
            ('127.0.0.1', 0), partial(Site, directory=str(BUILD / 'site'))) as server:
        window_manager(width, height)
        server.state = None
        threading.Thread(target=server.serve_forever, daemon=True).start()
        profile = Path(tmp) / 'profile'
        profile.mkdir()
        prefs = {'browser.shell.checkDefaultBrowser': False, 'browser.translations.enable': False,
                 'browser.startup.homepage_override.mstone': 'ignore', 'startup.homepage_welcome_url': '',
                 'webgl.force-enabled': True, 'gfx.webrender.software': True, 'layout.css.devPixelsPerPx': str(args.dpr),
                 'network.captive-portal-service.enabled': False, 'network.connectivity-service.enabled': False}
        (profile / 'user.js').write_text(''.join(f'user_pref("{k}", {json.dumps(v)});\n' for k,v in prefs.items()))
        env = dict(os.environ, HOME=tmp, XDG_CACHE_HOME=tmp+'/cache', XDG_CONFIG_HOME=tmp+'/config',
                   XDG_DATA_HOME=tmp+'/data', MOZ_ENABLE_WAYLAND='0', GDK_BACKEND='x11', LIBGL_ALWAYS_SOFTWARE='1')
        url = f'http://127.0.0.1:{server.server_port}/?touch=0'
        with open(out / 'firefox.log', 'w') as log, subprocess.Popen(
                ['firefox', '--no-remote', '--profile', str(profile), '--width', '1200', '--height', '900', url],
                stdout=log, stderr=log, env=env) as browser:
            try:
                check(server, browser, (width, height), args.dpr, out)
            finally:
                browser.terminate()
                try:
                    browser.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    browser.kill()
                    browser.wait()
                server.shutdown()


if __name__ == '__main__':
    main()
