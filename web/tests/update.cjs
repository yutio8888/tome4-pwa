#!/usr/bin/env node
'use strict';
// Short-lived, tiny site under a subdirectory. Use the production offline
// UI, installer, and cache generator without modifying the actual game.
const assert = require('node:assert/strict');
const path = require('node:path');
const {createHash} = require('node:crypto');
const {execFileSync} = require('node:child_process');
const fs = require('node:fs');
const {root, serve, launch, waitForAsync} = require('./driver.cjs');
const browserName = process.argv[2] || 'chromium';

async function run() {
  const folder = path.join(root, 'build/web/tests', browserName + '-update');
  const site = path.join(folder, 'game');
  fs.mkdirSync(site, {recursive:true});
  fs.writeFileSync(path.join(folder, 'index.html'), '<title>Outside game scope</title>');
  const build = version => {
    fs.writeFileSync(path.join(site, 'index.html'),
      '<!doctype html><html data-build="site" data-revision=""><meta charset="utf-8"><title>Revision ' + version +
      '</title><section id="offline" hidden><button id="cache-game"></button><p id="offline-state"></p></section>' +
      '<section id="updates" hidden><span id="revision"></span><p id="update-state"></p>' +
      '<button id="check-update" disabled></button></section>' +
      '<script src="asset-cache.js"></script><script src="offline.js"></script>' +
      '<script>if (location.search.includes("auto")) OfflineGame.watch(manual => ' +
      '!window.playing && (!window.dialogOpen || manual));</script></html>');
    fs.copyFileSync(path.join(root, 'web/asset-cache.js'), path.join(site, 'asset-cache.js'));
    fs.copyFileSync(path.join(root, 'web/offline.js'), path.join(site, 'offline.js'));
    const content = 'payload ' + version;
    const integrity = 'sha256-' + createHash('sha256').update(content).digest('base64');
    fs.writeFileSync(path.join(site, 'assets.json'), JSON.stringify({version, integrity, bytes:Buffer.byteLength(content)}));
    fs.writeFileSync(path.join(site, 'assets.bin'), content);
    execFileSync('python3', ['-B', '-c', [
      'from pathlib import Path',
      'import package, sys',
      'site = Path(sys.argv[1])',
      'for name in package.CACHE_FILES:',
      '    f = site / name',
      '    if not f.exists(): f.write_bytes(b"fixture")',
      'page = site / "index.html"',
      'page.write_text(package.versioned_page(site, page.read_text()))',
      '(site / "offline-worker.js").write_text(package.offline_worker(site), encoding="utf-8")'
    ].join('\n'), site], {cwd:path.join(root, 'web')});
  };
  build('first');
  const logPath = path.join(folder, 'server.log');
  const log = fs.createWriteStream(logPath);
  const server = serve(folder, log);
  let browser;
  try {
    const rootURL = await server.url;
    const url = rootURL + 'game/';
    browser = await launch(browserName);
    const context = await browser.newContext();
    const page = await context.newPage();
    const monitor = await context.newPage();
    await monitor.goto(rootURL);
    const visit = async version => {
      await page.goto(url + '?touch=1');
      await page.waitForSelector('#cache-game:enabled');
      assert.equal(await page.title(), 'Revision ' + version);
    };
    const update = () => page.evaluate(async () => {
      const reg = await navigator.serviceWorker.getRegistration();
      const state = new Promise(resolve => reg.addEventListener('updatefound', () => {
        const worker = reg.installing;
        worker.addEventListener('statechange', () => {
          if (['installed','redundant'].includes(worker.state)) resolve(worker.state);
        });
      }, {once:true}));
      await reg.update();
      return Promise.race([state, new Promise(resolve => setTimeout(() => resolve('timeout'), 9000))]);
    });
    await visit('first');
    const warm = () => page.evaluate(async () => {
      const manifest = await (await fetch('assets.json')).json();
      window.transferred = [];
      const data = await OfflineGame.onlinePack(manifest, n => transferred.push(n));
      return new Response(data.body).text();
    });
    for (const bad of ['short', 'payload other', 'payload first extra']) {
      fs.writeFileSync(path.join(site, 'assets.bin'), bad);
      await assert.rejects(warm(), /资源不完整/);
      assert.equal(await page.evaluate(async () => (await caches.keys()).length), 0);
    }
    fs.writeFileSync(path.join(site, 'assets.bin'), 'payload first');
    assert.equal(await warm(), 'payload first');
    assert.equal(await page.evaluate(() => transferred.at(-1)), 'payload first'.length);
    await waitForAsync(page, async () => (await caches.keys()).length === 1 &&
      !!await caches.match('assets.bin?v=first'));
    assert.ok(!await page.evaluate(async () => !!await navigator.serviceWorker.getRegistration()));
    fs.renameSync(path.join(site, 'assets.bin'), path.join(site, 'held.bin'));
    assert.equal(await warm(), 'payload first');
    assert.deepEqual(await page.evaluate(() => transferred), []);
    // No network copy of the pack exists during installation.
    await page.click('#cache-game');
    await page.waitForFunction(() => navigator.serviceWorker.controller && !document.querySelector('#cache-game').disabled);
    const first = await page.evaluate(() => caches.keys());
    assert.equal(first.length, 2);
    assert.equal(first.filter(name => name.includes(':pack:')).length, 1);
    assert.match(await page.locator('#offline-state').innerText(), /已就绪/);
    fs.renameSync(path.join(site, 'held.bin'), path.join(site, 'assets.bin'));
    build('second');
    fs.writeFileSync(path.join(site, 'assets.bin'), 'partially uploaded');
    assert.equal(await update(), 'redundant', 'incomplete build replaced working cache');
    assert.deepEqual(await page.evaluate(() => caches.keys()), first);
    assert.equal(await page.evaluate(async () => (await fetch('assets.bin?v=first')).text()), 'payload first');

    // Model the pre-shared-pack cache. The launcher can retire the exact
    // two legacy HTTP URLs, never a different scope or arbitrary query.
    const legacy = 'assets.bin?v=' + 'a'.repeat(64);
    const seedLegacy = () => page.evaluate(async legacy => {
      const key = 'te4-web:' + new URL('./', location).href + ':' + 'b'.repeat(64);
      const cache = await caches.open(key);
      for (const path of ['../' + legacy, legacy + '&extra=1', legacy])
        await cache.put(path, new Response('old'));
    }, legacy);
    await seedLegacy();
    await page.evaluate(() => {
      document.querySelector('#offline-state').addEventListener('te4-update', e => {
        window.updateNotice = e.target.dataset.updateReady;
      });
    });
    build('third');
    assert.equal(await update(), 'installed');
    await page.waitForFunction(() => document.querySelector('#offline-state').dataset.updateReady);
    assert.match(await page.evaluate(() => window.updateNotice), /新版本已准备好/);
    const title = await page.evaluate(async () => (await fetch('index.html')).text());
    assert.match(title, /Revision first/);
    await page.goto('about:blank');
    await waitForAsync(monitor, async () => {
      const reg = await navigator.serviceWorker.getRegistration('./game/');
      return reg?.active?.state === 'activated' && !reg.waiting && (await caches.keys()).length === 2;
    });
    assert.ok(await monitor.evaluate(() => !navigator.serviceWorker.controller));
    await visit('third');
    assert.equal(await page.evaluate(async () => (await fetch('assets.bin?v=third')).text()), 'payload third');
    assert.equal(await page.evaluate(async () => !!await caches.match('assets.bin?v=first')), false);
    assert.notDeepEqual(await page.evaluate(() => caches.keys()), first);
    await page.evaluate(async () => {
      const shell = (await caches.keys()).find(name => !name.includes(':pack:'));
      await (await caches.open(shell)).delete('tome.wasm');
    });
    await visit('third');
    await page.getByText('修复离线包', {exact:true}).click();
    await page.waitForFunction(() => document.querySelector('#offline-state').textContent.includes('已就绪'));
    assert.ok(await page.evaluate(async () => !!await caches.match('tome.wasm')));

    // On a generic static host there is no opt-in header. Even a legacy
    // cache must not lead to downloading the two old URLs all over again.
    await seedLegacy();
    build('fourth');
    assert.equal(await update(), 'installed');
    await page.evaluate(async () => {
      const keys = await caches.keys();
      for (const key of keys) {
        const cache = await caches.open(key);
        const manifest = await cache.match('assets.json');
        if (!manifest) continue;
        if ((await manifest.clone().json()).version === 'fourth') {
          const headers = new Headers(manifest.headers);
          headers.delete('X-TE4-Retire');
          await cache.put('assets.json', new Response(manifest.body, {headers}));
        }
      }
    });
    await page.goto('about:blank');
    await waitForAsync(monitor, async () => {
      const reg = await navigator.serviceWorker.getRegistration('./game/');
      return reg?.active?.state === 'activated' && !reg.waiting && (await caches.keys()).length === 2;
    });
    await visit('fourth');
    const logData = fs.readFileSync(logPath, 'utf8');
    const retired = [...logData.matchAll(/"GET (\S+) HTTP\/1[.]\d" 204 /g)].map(match => match[1]).sort();
    assert.deepEqual(retired, ['/game/' + legacy, '/game/' + legacy + '&decode=1']);
    assert.equal(logData.split(legacy).length - 1, 2, 'unexpected legacy download');
    assert.equal(await (await fetch(url + legacy)).text(), 'payload fourth');

    // From here on the test never asks the browser to update a registration.
    // Exercise the page's own triggers, including a resumed home-screen app.
    const automatic = url + '?auto=1';
    const current = version => page.waitForFunction(version =>
      document.title === 'Revision ' + version && !document.querySelector('#check-update')?.disabled &&
      document.querySelector('#update-state')?.textContent.includes('最新版本'), version);
    const prepared = () => page.waitForFunction(() =>
      document.querySelector('#check-update').textContent === '立即更新' &&
      !document.querySelector('#check-update').disabled);
    const reconnect = () => page.evaluate(() => window.dispatchEvent(new Event('online')));
    const evict = async version => {
      const removed = await page.evaluate(async version => {
        let shell = false, pack = false;
        for (const key of await caches.keys()) {
          const cache = await caches.open(key);
          const manifest = await cache.match('assets.json');
          if (manifest && (await manifest.json()).version === version) shell = await cache.delete('tome.wasm');
          if (await cache.delete('assets.bin?v=' + version)) pack = true;
        }
        return shell && pack;
      }, version);
      assert.ok(removed, 'missing test files for ' + version);
    };
    const watchErrors = [];
    page.on('pageerror', e => watchErrors.push(e.message));
    await page.bringToFront();
    await page.goto(automatic);
    await current('fourth');
    const label = await page.locator('#revision').textContent();
    assert.match(label, /^[0-9a-f]{10}$/);
    await page.evaluate(() => { window.playing = true; });
    build('fifth');
    await reconnect();
    await prepared();
    await page.click('#check-update');
    assert.match(await page.locator('#update-state').textContent(), /回到主菜单/);
    await page.waitForTimeout(1700);
    assert.equal(await page.title(), 'Revision fourth');
    assert.equal(await page.evaluate(async () => (await fetch('assets.bin?v=fourth')).text()), 'payload fourth');
    await page.evaluate(() => { window.playing = false; });
    await current('fifth');
    assert.notEqual(await page.locator('#revision').textContent(), label);
    assert.equal(await page.evaluate(async () => (await caches.keys()).length), 2);

    build('sixth');
    await page.evaluate(() => { window.dialogOpen = true; });
    await page.click('#check-update');
    await prepared();
    await page.waitForTimeout(2050);
    assert.equal(await page.title(), 'Revision fifth');
    // A browser can evict files between installation and activation,
    // e.g. while the player finishes a session. A failed repair must
    // leave the current game intact and the same update retryable.
    await evict('sixth');
    fs.writeFileSync(path.join(site, 'assets.bin'), 'incomplete repair');
    await page.click('#check-update');
    await page.waitForFunction(() => document.querySelector('#update-state')?.textContent.includes('更新未完成'));
    assert.equal(await page.title(), 'Revision fifth');
    assert.equal(await page.evaluate(async () => (await fetch('assets.bin?v=fifth')).text()), 'payload fifth');
    build('sixth');
    // Re-enter play during the real repair. Neither activation nor reload
    // is safe until the user returns to the menu again.
    await page.evaluate(() => {
      const send = ServiceWorker.prototype.postMessage;
      ServiceWorker.prototype.postMessage = function(...args) {
        if (args[0] === 'te4-repair') {
          window.playing = true;
          ServiceWorker.prototype.postMessage = send;
        }
        return Reflect.apply(send, this, args);
      };
    });
    await page.click('#check-update');
    await prepared();
    assert.ok(await page.evaluate(() => window.playing));
    assert.equal(await page.title(), 'Revision fifth');
    assert.ok(await page.evaluate(async () => !!(await navigator.serviceWorker.getRegistration()).waiting));
    await page.evaluate(() => { window.playing = false; });
    await page.click('#check-update');
    await current('sixth');
    assert.equal(await page.evaluate(async () => (await caches.match('assets.bin?v=sixth')).text()), 'payload sixth');
    assert.ok(await page.evaluate(async () => !!await caches.match('tome.wasm')));

    // An in-scope window other than the requester blocks skipWaiting. The
    // monitor page outside this subdirectory must never block the switch.
    const second = await context.newPage();
    await second.goto(url);
    await page.bringToFront();
    // The host may already have replaced the damaged waiting version.
    await page.evaluate(() => { window.playing = true; });
    build('superseded');
    await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent('pageshow', {persisted:true})));
    await prepared();
    await evict('superseded');
    build('seventh');
    await page.evaluate(() => { window.playing = false; });
    await page.click('#check-update');
    await page.waitForFunction(() => document.querySelector('#update-state').textContent.includes('其他游戏窗口'));
    assert.equal(await page.title(), 'Revision sixth');
    assert.equal(await second.title(), 'Revision sixth');
    await second.close();
    await current('seventh');

    // A partial upload must not reload even an idle page.
    build('eighth');
    fs.writeFileSync(path.join(site, 'assets.bin'), 'partial');
    await reconnect();
    await page.waitForFunction(() => document.querySelector('#update-state').textContent.includes('继续使用当前版本'));
    assert.equal(await page.title(), 'Revision seventh');
    assert.equal(await page.evaluate(async () => (await caches.keys()).length), 2);
    build('eighth');
    await page.reload();
    await current('eighth');
    assert.equal(await page.evaluate(async () => (await fetch('assets.bin?v=eighth')).text()), 'payload eighth');
    assert.equal(await page.evaluate(async () => (await navigator.serviceWorker.getRegistration()).waiting), null);

    // A standalone launch without the offline pack must stay opt-in.
    await page.click('#cache-game');
    await page.waitForFunction(() => document.querySelector('#cache-game').dataset.installed === 'false');
    await page.addInitScript(() => Object.defineProperty(navigator, 'standalone', {value:true}));
    await page.goto(automatic);
    await current('eighth');
    build('ninth');
    await reconnect();
    await page.waitForFunction(() => document.title === 'Revision ninth' &&
      document.querySelector('#check-update')?.disabled === false);
    await page.click('#check-update');
    await current('ninth');
    assert.ok(!await page.evaluate(async () => !!await navigator.serviceWorker.getRegistration()));
    assert.equal(await page.evaluate(async () => (await caches.keys()).length), 0);
    assert.deepEqual(watchErrors, []);
    console.log(browserName, 'automatic update PASS • startup, reconnect, resume, idle gate, dialogs, multiple tabs, partial upload, manual switch and online-only mode');
    console.log(browserName, 'update PASS • warm pack reuse, active and waiting repairs, superseded build, subpath, retain live version, legacy URLs');
  } finally {
    await browser?.close();
    await server.close();
    log.end();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
