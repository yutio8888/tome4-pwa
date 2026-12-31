#!/usr/bin/env python3
"""Linux background CPU regression using native tabs in a private Xvfb.

Run smoke.cjs chromium first for its disposable Rowan backup. Unlike
Playwright's focus emulation, Ctrl+T here changes document.visibilityState.
Count the entire isolated browser process tree, including GPU helpers.
"""
import argparse
from functools import partial
from http.server import ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time

from Xlib import X, XK, display
from Xlib.ext import xtest
from firefox_fullscreen import BUILD, SAVE, Site, window_manager

# Observe the pinned SDK's frame counter without instrumenting the frame path.
PROBE = """
<script>
(async () => {
  const until = async check => {
    while (!check()) await new Promise(resolve => setTimeout(resolve, 120));
  };
  const post = (event, extra = {}) => fetch('/state', {method:'POST',body:JSON.stringify({
    event, visibility:document.visibilityState, scene, ...extra
  })});
  await until(() => running && scene === 0 && !saves.pending);
  if (!Characters.list(Module.FS).length) {
    await restoreBackup(await (await fetch('/fixture')).blob());
    await until(() => !saves.pending);
    location.reload();
    return;
  }
  focusGame();
  pressGameKey('Enter');
  await until(() => scene === 2 && !saves.pending && !automatic.busy);
  const frame = () => MainLoop.currentFrameNumber;
  const first = frame();
  await until(() => frame() > first + 5);
  document.addEventListener('visibilitychange', async () => {
    const current = frame();
    if (document.hidden) {
      await post('hidden', {frame:current});
      return;
    }
    await until(() => frame() > current + 5 && !saves.pending && !automatic.busy);
    const before = Number(saves.lastSave);
    if (!Module._te4_browser_save()) throw Error('Save rejected after resume');
    await until(() => Number(saves.lastSave) > before && !saves.pending && !automatic.busy);
    await post('resumed', {frame:current, after:frame(), saved:Number(saves.lastSave)});
  });
  await post('ready', {frame:frame(), browser:navigator.userAgent});
})().catch(error => fetch('/state', {method:'POST',body:JSON.stringify({error:String(error)})}));
</script>"""


class GameSite(Site):
    # The disposable profile uses this loopback server as a rejecting
    # proxy. Never relay external traffic or include first-run downloads
    # in the game's CPU samples.
    def do_CONNECT(self):
        self.send_error(403)

    def do_GET(self):
        if not self.path.startswith('/'):
            return self.send_error(403)
        if not self.path.startswith('/?'):
            return super().do_GET()
        html = (Path(self.directory) / 'index.html').read_text()
        body = html.replace('</body>', PROBE + '</body>').encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def cpu_ticks(pid):
    # Include exited, reaped children via cutime/cstime. Enumerate only this
    # test's descendants. A child may exit while reading its task files.
    pending, seen, total = [str(pid)], set(), 0
    while pending:
        child = pending.pop()
        if child in seen:
            continue
        seen.add(child)
        proc = Path('/proc') / child
        try:
            fields = (proc / 'stat').read_text().rsplit(')', 1)[1].split()
            total += sum(map(int, fields[11:15]))
            for children in proc.glob('task/*/children'):
                try:
                    pending.extend(children.read_text().split())
                except (FileNotFoundError, ProcessLookupError):
                    pass
        except (FileNotFoundError, ProcessLookupError):
            pass
    return total, len(seen)


def check(server, browser, seconds):
    screen = display.Display()

    def chord(key):
        ctrl, code = (screen.keysym_to_keycode(XK.string_to_keysym(k)) for k in ('Control_L', key))
        for action, symbol in ((X.KeyPress, ctrl), (X.KeyPress, code),
                               (X.KeyRelease, code), (X.KeyRelease, ctrl)):
            xtest.fake_input(screen, action, symbol)
        screen.sync()

    def expect(event, timeout):
        until = time.monotonic() + timeout
        while time.monotonic() < until:
            state = server.state
            if browser.poll() is not None or 'error' in state:
                raise RuntimeError((browser.returncode, state))
            if state.get('event') == event:
                print(json.dumps(state), flush=True)
                return state
            time.sleep(.1)
        raise TimeoutError((event, server.state))

    ready = expect('ready', 100)
    assert ready['visibility'] == 'visible'
    chord('t')
    hidden = expect('hidden', 12)
    assert hidden['visibility'] == 'hidden'
    # Let the browser finish creating its own blank foreground tab.
    time.sleep(2)
    rate = os.sysconf('SC_CLK_TCK')
    start, count = cpu_ticks(browser.pid)
    stamp = time.monotonic()
    prev, last, samples = start, stamp, []
    for _ in range(seconds):
        time.sleep(1)
        end, count2 = cpu_ticks(browser.pid)
        now = time.monotonic()
        assert count2 > 1 and end >= prev, (prev, end, count, count2)
        samples.append(100 * (end - prev) / rate / (now - last))
        prev, last = end, now
    elapsed = now - stamp
    percent = 100 * (end - start) / rate / elapsed
    print(json.dumps(dict(seconds=round(elapsed, 2), processes=[count, count2],
                          peakOneSecond=round(max(samples), 2),
                          peakMachine=round(max(samples) / os.cpu_count(), 2),
                          percentOneCore=round(percent, 2),
                          percentMachine=round(percent / os.cpu_count(), 2))), flush=True)
    assert server.state == hidden
    chord('Tab')
    resumed = expect('resumed', 45)
    screen.close()
    assert resumed['visibility'] == 'visible' and resumed['scene'] == 2
    assert resumed['frame'] == hidden['frame'] and resumed['after'] > resumed['frame']
    assert max(samples) < 50, 'Isolated browser exceeded half of one logical core'
    print('PASS hidden tab, zero engine frames, CPU, resume and save', flush=True)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('browser', choices=('firefox', 'chromium'))
    cli.add_argument('--site', type=Path, default=BUILD / 'site')
    cli.add_argument('--seconds', type=int, default=10)
    cli.add_argument('--private-display', action='store_true', help=argparse.SUPPRESS)
    args = cli.parse_args()
    if not SAVE.is_file() or args.seconds < 5:
        cli.error('Need smoke.cjs chromium backup and at least 5 seconds')
    if not args.private_display:
        # Xvfb changes DISPLAY only. Chromium can otherwise choose the
        # desktop's Wayland socket and open in front of the real user.
        env = os.environ.copy()
        for key in ('DISPLAY', 'XAUTHORITY', 'WAYLAND_DISPLAY', 'WAYLAND_SOCKET',
                    'DBUS_SESSION_BUS_ADDRESS', 'XDG_RUNTIME_DIR'):
            env.pop(key, None)
        subprocess.run(['xvfb-run', '-a', '-s', '-screen 0 1280x960x24 -nolisten tcp',
                        sys.executable, '-B', __file__, *sys.argv[1:], '--private-display'], check=True, env=env)
        return
    if ('xvfb-run.' not in os.environ.get('XAUTHORITY', '') or not os.environ.get('DISPLAY') or
            'WAYLAND_DISPLAY' in os.environ or 'WAYLAND_SOCKET' in os.environ):
        raise SystemExit('Use an isolated xvfb-run display.')
    out = BUILD / 'tests' / ('background-' + args.browser)
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out) as tmp, ThreadingHTTPServer(
            ('127.0.0.1', 0), partial(GameSite, directory=str(args.site.resolve()))) as server:
        window_manager(1280, 960)
        server.state = {}
        threading.Thread(target=server.serve_forever, daemon=True).start()
        profile = Path(tmp) / 'profile'
        profile.mkdir()
        env = dict(os.environ, HOME=tmp, XDG_CACHE_HOME=tmp+'/cache', XDG_CONFIG_HOME=tmp+'/config',
                   XDG_DATA_HOME=tmp+'/data', XDG_RUNTIME_DIR=tmp, XDG_SESSION_TYPE='x11',
                   DBUS_SESSION_BUS_ADDRESS='unix:path=/dev/null',
                   MOZ_ENABLE_WAYLAND='0', GDK_BACKEND='x11', LIBGL_ALWAYS_SOFTWARE='1')
        url = f'http://127.0.0.1:{server.server_port}/?touch=0'
        if args.browser == 'firefox':
            prefs = {'browser.shell.checkDefaultBrowser': False, 'browser.translations.enable': False,
                     'browser.startup.homepage_override.mstone': 'ignore', 'startup.homepage_welcome_url': '',
                     'browser.newtabpage.enabled': False, 'webgl.force-enabled': True, 'gfx.webrender.software': True,
                     'network.proxy.type': 1, 'network.proxy.no_proxies_on': '127.0.0.1,localhost',
                     'network.proxy.http': '127.0.0.1', 'network.proxy.http_port': server.server_port,
                     'network.proxy.ssl': '127.0.0.1', 'network.proxy.ssl_port': server.server_port,
                     'network.captive-portal-service.enabled': False, 'network.connectivity-service.enabled': False}
            (profile / 'user.js').write_text(''.join(f'user_pref("{k}", {json.dumps(v)});\n' for k,v in prefs.items()))
            cmd = ['firefox', '--no-remote', '--profile', str(profile), '--width', '1200', '--height', '900']
        else:
            exe = os.environ.get('WEB_CHROMIUM') or subprocess.check_output(
                ['node', '-p', "require('playwright').chromium.executablePath()"], text=True).strip()
            cmd = [exe, '--ozone-platform=x11', '--user-data-dir=' + str(profile),
                   '--proxy-server=http://127.0.0.1:' + str(server.server_port),
                   '--no-first-run', '--no-default-browser-check',
                   '--disable-background-networking', '--disable-sync', '--enable-unsafe-swiftshader',
                   '--use-angle=swiftshader', '--window-size=1200,900']
        with open(out / 'browser.log', 'w') as log, subprocess.Popen(
                cmd + [url], stdout=log, stderr=log, env=env) as browser:
            try:
                check(server, browser, args.seconds)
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
