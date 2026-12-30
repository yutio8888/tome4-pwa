#!/usr/bin/env node
'use strict';
const assert = require('node:assert/strict');
const path = require('node:path');
const {pathToFileURL} = require('node:url');
const {root, serve, launch, waitForAsync, clickTool} = require('./driver.cjs');
const name = process.argv[2] || 'chromium';

async function run() {
  const server = serve();
  let browser;
  try {
    const url = await server.url;
    browser = await launch(name);
    const cases = [
      ['file', /静态站点入口/],
      ['storage.js', /storage\.js/],
      ['tome.js', /tome\.js/],
      ['tome.wasm', /tome\.wasm/],
      ['assets.json', /assets\.json/],
      ['assets.bin', /资源不完整/],
      ['WebGL', /WebGL 2/],
      ['IndexedDB', /存档/]
    ];
    for (const [failure, pattern] of cases) {
      const page = await browser.newPage();
      page.setDefaultTimeout(12000);
      if (failure === 'WebGL') {
        await page.addInitScript(() => {
          const get = HTMLCanvasElement.prototype.getContext;
          HTMLCanvasElement.prototype.getContext = function(mode, ...args) {
            return mode === 'webgl2' ? null : get.call(this, mode, ...args);
          };
        });
      } else if (failure === 'IndexedDB') {
        await page.addInitScript(() => Object.defineProperty(window, 'indexedDB', {value:null}));
      } else if (failure !== 'file') {
        await page.route(url + failure + '*', route => failure === 'assets.bin' ?
          route.fulfill({status:200, body:'incomplete'}) : route.fulfill({status:404, body:''}));
      }
      await page.goto(failure === 'file' ?
        pathToFileURL(path.join(root, 'build/web/site/index.html')).href : url);
      await page.waitForSelector('#restart:visible');
      const message = await page.locator('#message').innerText();
      assert.match(message, pattern, failure + ' recovery: ' + message);
      assert.equal(await page.locator('#state').innerText(), '无法运行');
      assert.ok(await page.locator('#save').isDisabled());
      const profileLoaded = ['assets.json', 'assets.bin', 'WebGL'].includes(failure);
      assert.equal(await page.locator('#rescue').isVisible(), profileLoaded);
      assert.equal(await page.locator('#files').isEnabled(), profileLoaded);
      console.log(name, 'recovery PASS', failure);
      await page.close();
    }
    for (const plain of [true, false]) {
      const page = await browser.newPage();
      // Test both transfer modes on hosts without Cache Storage.
      await page.addInitScript(() => Object.defineProperty(window, 'caches', {value:null}));
      if (plain) {
        // Generic static hosts serve the compressed bytes as a plain file.
        await page.route(url + 'assets.bin*', route => route.fulfill({
          path:path.join(root, 'build/web/site/assets.bin'), contentType:'application/octet-stream'
        }));
      }
      const data = page.waitForResponse(response => response.url().startsWith(url + 'assets.bin?'));
      await page.goto(url);
      const headers = (await data).headers();
      assert.equal(headers['x-te4-pack'], plain ? undefined : 'expanded');
      if (!plain) assert.equal(headers['content-encoding'], 'gzip');
      await page.waitForFunction(() => running && scene === 0);
      assert.ok(await page.evaluate(() => Module.FS.analyzePath('/game/modules/tome/init.lua').exists));
      console.log(name, 'assets PASS', plain ? 'static file' : 'HTTP gzip');
      await page.close();
    }
    // Optional caching must not cost a playable session when the browser
    // blocks an API getter, refuses cache reads, or runs out of disk space.
    for (const failure of ['quota', 'read', 'caches', 'serviceWorker']) {
      const page = await browser.newPage();
      await page.addInitScript(failure => {
        window.blocked = false;
        const deny = () => {
          window.blocked = true;
          throw new DOMException('Blocked by test', failure === 'quota' ? 'QuotaExceededError' : 'SecurityError');
        };
        if (failure === 'quota') Cache.prototype.put = async () => deny();
        else if (failure === 'read') CacheStorage.prototype.match = async () => deny();
        else Object.defineProperty(failure === 'caches' ? window : navigator, failure, {get:deny});
      }, failure);
      await page.goto(url);
      await page.waitForFunction(() => document.getElementById('panel').dataset.failed ||
        (window.blocked && running && scene === 0), null, {timeout:15000});
      assert.ok(await page.evaluate(() => window.blocked && running && scene === 0),
        failure + ': ' + await page.locator('#message').innerText());
      if (['caches', 'serviceWorker'].includes(failure))
        assert.ok(await page.locator('#offline').evaluate(element => element.hidden));
      console.log(name, 'optional cache PASS', failure);
      await page.close();
    }
    // Hold back the response after the first chunk. A foreground download
    // should report bytes while the engine and cache still have no data.
    {
      const page = await browser.newPage();
      await page.addInitScript(() => {
        const original = window.fetch;
        const gate = new Promise(resolve => { window.resumePack = resolve; });
        window.fetch = async (...args) => {
          const response = await original(...args);
          if (!response.url.includes('/assets.bin?')) return response;
          const reader = response.body.getReader();
          const {value:first} = await reader.read();
          return new Response(new ReadableStream({
            async start(controller) {
              controller.enqueue(first.subarray(0, 4096));
              await gate;
              if (first.length > 4096) controller.enqueue(first.subarray(4096));
              for (;;) {
                const next = await reader.read();
                if (next.done) return controller.close();
                controller.enqueue(next.value);
              }
            }
          }));
        };
      });
      await page.goto(url);
      await page.waitForFunction(() => progress.value > 0 && progress.value < 80);
      assert.match(await page.locator('#message').innerText(), /下载素材.*MiB/);
      assert.equal(await page.evaluate(async () => running || (await caches.keys()).length > 0), false);
      await page.evaluate(() => window.resumePack());
      await page.waitForFunction(() => running && scene === 0);
      console.log(name, 'incremental download PASS');
      await page.close();
    }
    for (const installed of [false, true]) {
      const page = await browser.newPage();
      page.setDefaultTimeout(15000);
      await page.goto(url);
      await waitForAsync(page, async () => {
        if (!running || scene !== 0) return false;
        const key = (await caches.keys()).find(name => name.includes(':pack:'));
        return key && (await (await caches.open(key)).keys()).length === 1;
      });
      if (installed) {
        await clickTool(page, 'files');
        await page.click('#cache-game');
        await page.waitForFunction(() => navigator.serviceWorker.controller &&
          document.getElementById('cache-game').dataset.installed === 'true');
        // Simulate a browser rejecting no-store pack requests before
        // service worker dispatch, including on a cold offline restart.
        await page.addInitScript(() => {
          const original = window.fetch;
          window.fetch = (...args) => {
            if (String(args[0]).includes('assets.bin?')) {
              window.blockedPack = true;
              return Promise.reject(new TypeError('Offline'));
            }
            return original(...args);
          };
        });
        await page.reload();
        await page.waitForFunction(() => document.querySelector('#panel').dataset.failed || running && scene === 0);
        assert.ok(await page.evaluate(() => running && !window.blockedPack),
          'installed game must read its local pack without a network request');
        // Losing the entire entry is different from a truncated stream.
        // The owner must refill its own cache with the correct build.
        await page.evaluate(async () => {
          const name = (await caches.keys()).find(key => key.includes(':pack:'));
          await caches.delete(name);
        });
        await page.reload();
        await page.waitForFunction(() => document.querySelector('#panel').dataset.failed || running && scene === 0);
        assert.ok(await page.evaluate(() => running && !window.blockedPack),
          'missing installed pack: ' + await page.locator('#message').innerText());
        await page.waitForFunction(() => document.querySelector('#offline-state').textContent.includes('已就绪'));
      }
      const damage = () => page.evaluate(async () => {
        const name = (await caches.keys()).find(key => key.includes(':pack:'));
        const cache = await caches.open(name);
        const [request] = await cache.keys();
        await cache.put(request, new Response('truncated'));
        return request.url;
      });
      const pack = await damage();
      await page.reload();
      await page.waitForFunction(() => document.getElementById('panel').dataset.failed || running && scene === 0);
      assert.equal(await page.evaluate(() => running && scene === 0), true,
        'damaged pack: ' + await page.locator('#message').innerText());
      await waitForAsync(page, async pack => {
        const entry = await caches.match(pack);
        return entry && +(entry.headers.get('Content-Length')) > 1e6;
      }, pack);
      assert.equal(await page.evaluate(async () =>
        (await caches.keys()).filter(key => key.includes(':pack:')).length), 1);
      if (installed) {
        await server.close();
        await assert.rejects(fetch(url), 'test server still available');
        await page.goto('about:blank');
        await page.goto(url);
        await page.waitForFunction(() => document.getElementById('panel').dataset.failed || running && scene === 0);
        assert.ok(await page.evaluate(() => running && scene === 0),
          'offline after repair: ' + await page.locator('#message').innerText());
        await damage();
        await page.reload();
        await page.waitForSelector('#restart:visible');
        assert.match(await page.locator('#message').innerText(), /连接原站点/);
        await page.click('#rescue');
        assert.ok(await page.isDisabled('#export'));
        assert.match(await page.locator('#offline-state').innerText(), /无法读取/);
      }
      console.log(name, 'damaged pack PASS', installed ? 'offline installation' : 'ordinary visit');
      await page.close();
    }
  } finally {
    await browser?.close();
    server.close();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
