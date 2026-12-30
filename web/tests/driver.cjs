'use strict';
const {spawn} = require('node:child_process');
const path = require('node:path');
const {chromium, firefox} = require('playwright');

const root = path.resolve(__dirname, '../..');

function deployedUrl(standalone) {
  const url = process.env.WEB_TEST_URL;
  if (!url) return;
  const target = new URL(url);
  if (standalone || target.protocol !== 'https:' || !target.pathname.endsWith('/') ||
      target.search || target.hash || target.username || target.password || target.href !== url) {
    throw new Error('WEB_TEST_URL must be the canonical HTTPS game directory, including the trailing slash');
  }
  return url;
}

function serve(site = 'build/web/site', log = null) {
  return serverProcess(root, ['web/serve.py', '--site', site], log);
}

function servePackage(folder, log) {
  return serverProcess(folder, ['serve.py'], log);
}

// No launcher-specific response headers, rewrites or asset handling.
function serveStatic(folder) {
  return serverProcess(folder, ['-c', `
import http.server
with http.server.ThreadingHTTPServer(('127.0.0.1',0), http.server.SimpleHTTPRequestHandler) as server:
    print(f'http://127.0.0.1:{server.server_port}/', flush=True)
    server.serve_forever()
`]);
}

function serverProcess(cwd, args, log) {
  const server = spawn('python3', ['-B', ...args, '--port', '0'], {cwd});
  server.stderr.on('data', data => log?.write(data));
  const url = new Promise((resolve, reject) => {
    server.once('error', reject);
    server.once('exit', () => reject(new Error('Local server failed to start')));
    server.stdout.once('data', data => resolve(data.toString().trim()));
  });
  const stopped = new Promise(resolve => server.once('exit', resolve));
  return {url, close:() => { server.kill(); return stopped; }};
}

function browserOptions(name) {
  if (name === 'chromium') return {
    args:['--enable-unsafe-swiftshader', '--use-angle=swiftshader']
  };
  if (name === 'firefox') return {
    executablePath:process.env.WEB_FIREFOX,
    headless: !process.env.DISPLAY,
    env:{...process.env, MOZ_ENABLE_WAYLAND:'0', GDK_BACKEND:'x11'},
    firefoxUserPrefs:{'webgl.force-enabled':true, 'webgl.disabled':false, 'gfx.webrender.software':true}
  };
  throw new Error('Unknown browser ' + name);
}

function launch(name, rafHz) {
  const options = browserOptions(name);
  if (rafHz) {
    if (name !== 'firefox') throw new Error('--raf requires Firefox');
    options.firefoxUserPrefs['layout.frame_rate'] = rafHz;
  }
  return (name === 'chromium' ? chromium : firefox).launch(options);
}

// Keep the profile only across launches of the same test. Never open the
// user's browser profile or use its settings for offline restarts.
function launchPersistent(name, tmp, options) {
  const defaults = browserOptions(name);
  const browser = name === 'chromium' ? chromium : firefox;
  return browser.launchPersistentContext(path.join(tmp, 'profile'), {
    ...defaults, ...options,
    executablePath:defaults.executablePath || browser.executablePath(),
    env:{...(defaults.env || process.env), HOME:tmp,
      XDG_CONFIG_HOME:path.join(tmp, 'config'), XDG_DATA_HOME:path.join(tmp, 'share')}
  });
}

// Some driver builds treat a returned Promise as a truthy wait condition.
// Poll the resolved value for checks that access asynchronous browser APIs.
async function waitForAsync(page, check, arg) {
  const start = performance.now();
  while (!await page.evaluate(check, arg)) {
    if (performance.now() - start > 15000) throw new Error('Timed out waiting for ' + check);
    await new Promise(resolve => setTimeout(resolve, 40));
  }
}

// The same toolbar is now a modal. This also supports old releases in
// upgrade tests and the emergency tab when the canvas cannot take input.
async function openTools(page) {
  if (await page.locator('#tools').isVisible()) return;
  if (await page.locator('#tool-open').isVisible()) await page.locator('#tool-open').click();
  else {
    await page.waitForFunction(() => document.activeElement === canvas || document.activeElement === ime);
    await page.keyboard.press('Control+Comma');
  }
  await page.waitForSelector('#tools[open]');
}

async function clickTool(page, id) {
  await openTools(page);
  await page.locator('#' + id).click();
}

module.exports = {root, serve, servePackage, serveStatic, launch, launchPersistent, waitForAsync, deployedUrl, openTools, clickTool};
