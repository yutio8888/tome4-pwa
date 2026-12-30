#!/usr/bin/env node
'use strict';
// Launch a real, fresh browser profile against the packaged site. Interact
// through SDL input only. The checks after reload inspect persisted data.
const {strict: assert} = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const {pathToFileURL} = require('node:url');
const {root, serve, launch, deployedUrl, clickTool, openTools} = require('./driver.cjs');

const browserName = process.argv[2] || 'chromium';
const suffix = process.argv.includes('--unicode') ? '暮色中的白桦林' : '';
const hero = 'Rowan' + suffix;
const slot = suffix ? 'u_' + Buffer.from(hero).toString('hex') : 'rowan';
assert.ok(['chromium', 'firefox'].includes(browserName));
const cross = process.argv.includes('--cross');
const standalone = process.argv.includes('--standalone');
const recovery = process.argv.includes('--recovery');
const offline = process.argv.includes('--offline');
const deployed = deployedUrl(standalone);
assert.ok(!offline || !standalone, 'Only a served site uses the offline cache');
const out = path.join(root, 'build/web/tests', (deployed ? 'deployed-' : '') +
  browserName + (standalone ? '-file' : offline ? '-offline' : ''));
fs.mkdirSync(out, {recursive:true});
const logPath = path.join(out, 'session.log');
const log = fs.createWriteStream(logPath);
const lines = [], failures = [];
const received = text => {
  log.write(text + '\n');
  lines.push(text);
  if (/Lua Error:|\[COROUTINE\] error|^PageError|^Aborted|^RuntimeError|^WebGL: INVALID_|^GL_INVALID_/.test(text)) {
    failures.push(text);
  }
};

async function run() {
  const server = standalone || deployed ? null : serve(process.env.WEB_SITE, log);
  let browser, page;
  try {
    const url = standalone ? pathToFileURL(path.join(root, 'build/web/ToME4-1.7.6-OpenArt.html')).href :
      deployed || await server.url;
    const downloadTimeout = deployed ? 120000 : 22000;
    const start = performance.now();
    browser = await launch(browserName);
    const freshProfile = async () => {
      const context = await browser.newContext({viewport:{width:1280,height:800}, acceptDownloads:true});
      await context.route('**/*', route => {
        const request = route.request().url();
        if (request.startsWith(url) || request.startsWith('blob:') || request.startsWith('data:')) {
          return route.continue();
        }
        failures.push('Unexpected network request ' + request);
        return route.abort();
      });
      page = await context.newPage();
      page.on('pageerror', error => received('PageError ' + error.stack));
      page.on('console', msg => received(msg.text()));
      page.on('crash', () => failures.push('Page crashed'));
      page.setDefaultTimeout(22000);
      if (deployed) page.setDefaultNavigationTimeout(downloadTimeout);
      return context;
    };
    const context = await freshProfile();
    const screen = async name => {
      assert.deepEqual(failures, []);
      // Check the actual pixels, not only a successful bootstrap log.
      const colors = await page.evaluate(() => {
        const canvas = document.querySelector('#canvas');
        const check = document.createElement('canvas');
        check.width = 160; check.height = 100;
        const c = check.getContext('2d');
        c.drawImage(canvas, 0, 0, 160, 100);
        const rgba = c.getImageData(0, 0, 160, 100).data;
        return new Set(new Uint32Array(rgba.buffer)).size;
      });
      assert.ok(colors > 200, 'blank or nearly blank canvas: ' + colors);
      await page.screenshot({path:path.join(out, name + '.png')});
    };
    const wait = delay => page.waitForTimeout(delay);
    const waitLog = async (pattern, index = 0) => {
      for (let i = 0; i < 175; i++) {
        assert.deepEqual(failures, []);
        const line = lines.slice(index).find(line => pattern.test(line));
        if (line) return line;
        await wait(120);
      }
      throw new Error('Timed out waiting for ' + pattern);
    };
    const click = async (x, y) => {
      const box = await page.locator('#canvas').boundingBox();
      await page.mouse.click(box.x + x * box.width / 1280, box.y + y * box.height / 800);
      await wait(180);
    };
    const key = async code => {
      await page.keyboard.press(code);
      await wait(260);
    };
    const boot = async () => {
      await page.waitForSelector('#panel[hidden]', {state:'attached',timeout:downloadTimeout});
      await page.waitForFunction(() => document.activeElement === document.querySelector('#canvas'));
      await wait(450);
    };
    const history = async () => {
      await page.waitForFunction(() => !automatic.busy);
      const entries = await page.evaluate(() => copies.list());
      assert.ok(entries.length <= 2);
      return entries;
    };
    const saved = async (extra = []) => {
      await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
      if (recovery) {
        const entries = await history();
        assert.equal(entries[0]?.saved, await page.evaluate(() => Number(saves.lastSave)));
        assert.equal(entries[0].count, 1);
      }
      const keys = await page.evaluate(async () => {
        const db = await new Promise((resolve, reject) => {
          const req = indexedDB.open('/user');
          req.onsuccess = () => resolve(req.result);
          req.onerror = () => reject(req.error);
        });
        const result = await new Promise((resolve, reject) => {
          const req = db.transaction('FILE_DATA').objectStore('FILE_DATA').getAllKeys();
          req.onsuccess = () => resolve(req.result);
          req.onerror = () => reject(req.error);
        });
        db.close();
        return result;
      });
      for (const file of ['game.teag', 'cur.png', 'desc.lua', 'world.teaw', ...extra]) {
        const path = file === 'world.teaw' ? file : slot + '/' + file;
        assert.ok(keys.includes('/user/.t-engine/4.0/tome/save/' + path), 'missing ' + path);
      }
      assert.ok(!keys.some(name => name.endsWith('.tmp') || name.includes('/.import-')), 'partial save persisted');
    };

    await page.goto(url + '?debug=1');
    await boot();
    await waitLog(/active backend: webgl2/);
    await waitLog(/Loaded locale file:.*zh_hans/);
    console.log(browserName, 'menu in', Math.round(performance.now()-start), 'ms');
    await screen('01-menu');
    await key('Enter');
    await waitLog(/done loading module.*Age of Ascendancy/);
    await wait(750);
    await click(175,232); // Human
    await click(455,232); // Warrior
    await click(176,282); // Cornac
    await click(470,257); // Berserker
    await click(239,145);
    await page.waitForFunction(() => document.activeElement.id === 'ime');
    await page.keyboard.type('Rowann', {delay:40});
    await key('Backspace');
    if (suffix) await page.keyboard.insertText(suffix);
    await wait(250);
    await screen('02-birth');
    await click(178,674);
    await waitLog(/LEVEL_FIRST_FRAME zone=trollmire/);
    await wait(500);
    await key('Escape'); // initial talent allocation
    await wait(300);
    await key('Enter'); // starting quest
    await wait(400);
    await screen('03-map');
    // A targeted skill must suspend without starting its cooldown. A
    // cancelled talent must leave normal gameplay and saving available.
    const aim = lines.length;
    await key('1');
    await page.waitForFunction(() => scene === 1);
    assert.ok(await page.locator('#save').isDisabled());
    await screen('03a-target');
    await key('Control+s');
    assert.ok(!lines.slice(aim).some(s => /new save running in the pipe:/.test(s)));
    await key('Escape');
    await page.waitForFunction(() => scene === 2);
    await key('1');
    await page.waitForFunction(() => scene === 1);
    await key('Escape');
    await page.waitForFunction(() => scene === 2);
    await clickTool(page, 'help');
    assert.ok(await page.locator('#guide').isVisible());
    const dialogIndex = lines.length;
    await key('ArrowRight');
    await key('Escape');
    assert.ok(!await page.locator('#guide').isVisible());
    assert.equal(await page.evaluate(() => document.activeElement.id), 'canvas');
    assert.ok(!lines.slice(dialogIndex).some(line => /Actor:move.*Rowan/.test(line)));
    // The procedurally generated trees can block a particular direction.
    // Find a free square, then return to the entrance after reloading.
    const moveRE = new RegExp('Actor:move.*' + hero + String.raw`\s+move from\s+(\d+)\s+(\d+)\s+to\s+(\d+)\s+(\d+)`);
    let move, forward, reverse;
    for (const [outbound, back] of [['ArrowRight','ArrowLeft'], ['ArrowDown','ArrowUp'],
      ['ArrowUp','ArrowDown'], ['Numpad3','Numpad7'], ['Numpad9','Numpad1']]) {
      const before = lines.length;
      await key(outbound);
      const match = lines.slice(before).find(line => moveRE.test(line))?.match(moveRE);
      if (match && (match[1] !== match[3] || match[2] !== match[4])) {
        move = match; forward = outbound; reverse = back;
        break;
      }
    }
    assert.ok(move, 'could not move off the starting tile');
    // A previously free tile can be occupied by a wandering monster. An
    // attack logs a move from a square to itself. Check the origin every
    // turn, and require an actual move to the original destination.
    const step = async direction => {
      const from = direction === forward ? move.slice(1,3) : move.slice(3,5);
      const to = direction === forward ? move.slice(3,5) : move.slice(1,3);
      for (let i = 0; i < 6; i++) {
        const index = lines.length;
        await key(direction);
        const action = (await waitLog(moveRE, index)).match(moveRE);
        assert.deepEqual(action.slice(1,3), from, 'unexpected starting tile');
        if (action[1] === action[3] && action[2] === action[4]) continue;
        assert.deepEqual(action.slice(3,5), to, 'unexpected destination');
        return;
      }
      assert.fail('could not enter the expected tile after 6 turns');
    };
    await key('i');
    await wait(400);
    await waitLog(/Loading tile.*object\/artifact\/orb_scrying/);
    await screen('04-inventory');
    await key('Escape');
    await wait(380);
    if (recovery) {
      await page.waitForFunction(() => !saves.pending);
      // Force the first character write to be rejected, leaving the
      // validated MEMFS archive available for export and retry.
      await page.evaluate(() => {
        const sync = saves.sync;
        saves.sync = (populate, done) => {
          if (!saves.writingCharacter) return sync(populate, done);
          saves.sync = sync;
          setTimeout(() => done(new DOMException('Test storage full', 'QuotaExceededError')), 10);
        };
      });
    }
    const saveStart = performance.now();
    await key('Control+s');
    if (recovery) {
      await page.waitForSelector('#tool-open.failure');
      await openTools(page);
      await page.waitForSelector('#retry:visible');
      assert.equal(await page.locator('#state').innerText(), '写入失败');
      assert.ok(await page.evaluate(() => saves.pending && !saves.lastSave));
      assert.deepEqual(await history(), [], 'failed primary write rotated history');
      await clickTool(page, 'files');
      assert.ok(await page.locator('#storage-warning').isVisible());
      assert.ok(await page.locator('#export').isEnabled());
      const event = page.waitForEvent('download');
      await page.locator('#export').click();
      await (await event).saveAs(path.join(out, 'emergency.te4web'));
      await page.waitForFunction(() => !transferring);
      await screen('04a-storage-full');
      await key('Escape');
      await clickTool(page, 'retry');
    }
    await saved();
    await waitLog(/checked validity of type\s+game\s+.*all fine/);
    console.log(browserName, 'local save in', Math.round(performance.now() - saveStart), 'ms');
    await screen('05-saved');

    // An extra tab must never overwrite a live profile.
    if (await page.evaluate(() => Boolean(navigator.locks))) {
      const other = await context.newPage();
      await other.goto(url);
      await other.waitForFunction(() => document.body.innerText.includes('另一个标签页'));
      assert.ok(await other.locator('#rescue').isHidden());
      assert.ok(await other.locator('#files').isDisabled());
      await other.close();
    }

    const index = lines.length;
    await page.setViewportSize({width:990,height:704});
    await page.reload();
    await boot();
    await screen('06-continue');
    // Continue is centred horizontally, with a fixed offset inside the
    // game. This viewport is narrower than the minimum desktop layout.
    const [cx, cy] = await page.evaluate(() => {
      const box = canvas.getBoundingClientRect();
      return [box.x + box.width / 2, box.y + 124 * box.height / canvas.height];
    });
    await page.mouse.click(cx, cy);
    await waitLog(/done loading module.*Age of Ascendancy/, index);
    await waitLog(/Updating zone name.*巨魔沼泽/, index);
    await wait(520);
    await screen('07-reloaded');
    await step(reverse);
    await clickTool(page, 'save');
    await saved();

    await clickTool(page, 'files');
    assert.ok(!await page.locator('#import').isVisible());
    if (recovery) {
      assert.equal((await history()).length, 2);
      await page.waitForSelector('#history-list > div:nth-child(2)');
      assert.equal(await page.locator('[data-restore]').count(), 0);
      const snapshot = page.waitForEvent('download');
      await page.locator('#history-list button').first().click();
      const archive = path.join(out, 'auto.te4web');
      await (await snapshot).saveAs(archive);
      assert.ok(fs.statSync(archive).size > 5000);
      await screen('07a-backups');
    }
    const event = page.waitForEvent('download');
    await page.locator('#export').click();
    const backup = path.join(out, 'rowan.te4web');
    await (await event).saveAs(backup);
    assert.ok(fs.statSync(backup).size > 5000);
    await context.close();
    if (cross) {
      await browser.close();
      const next = browserName === 'chromium' ? 'firefox' : 'chromium';
      console.log(browserName, '->', next, 'loading', hero);
      browser = await launch(next);
    }

    // A fresh browser profile must be able to resume the downloaded
    // character without copying settings, metadata or the world cache.
    await freshProfile();
    await page.goto(url + '?debug=1');
    await boot();
    await clickTool(page, 'files');
    assert.ok(await page.locator('#import').isVisible());
    assert.ok(await page.locator('#export').isDisabled());
    if (recovery) {
      // The fresh instance has no primary saves. Seed only its independent
      // history with an actual automatic download from the original profile.
      const archive = fs.readFileSync(path.join(out, 'auto.te4web')).toString('base64');
      const ids = await page.evaluate(async encoded => {
        const file = new Blob([Uint8Array.from(atob(encoded), c => c.charCodeAt(0))]);
        const date = Date.now();
        for (let i = 0; i < 3; i++) await copies.put(file, date, 1);
        return (await copies.list()).map(x => x.id);
      }, archive);
      assert.deepEqual(ids, [3,2]);
      // Abort after scheduling both sides of a rotation. The two previously
      // committed records must both remain recoverable.
      await page.evaluate(async () => {
        const rotate = copies.transaction;
        copies.transaction = (mode, run) => rotate.call(copies, mode, (entries, files) => {
          run(entries, files);
          entries.transaction.abort();
        });
        try { await copies.put(new Blob(['incomplete']), Date.now(), 1); }
        catch { return; }
        finally { copies.transaction = rotate; }
        throw new Error('aborted rotation completed');
      });
      await page.reload();
      await boot();
      await clickTool(page, 'files');
      await page.waitForSelector('#history-list > div:nth-child(2) [data-restore]');
      assert.deepEqual((await history()).map(x => x.id), ids);
      await screen('07b-recover');
      await page.locator('[data-restore]').first().click();
      await page.waitForFunction(() => !transferring && !saves.pending);
      assert.match(await page.locator('#result').innerText(), /已加入 1 个角色/);
      await page.locator('[data-restore]').last().click();
      await page.waitForFunction(() => !transferring && !saves.pending);
      assert.match(await page.locator('#result').innerText(), /本地已有全部同名角色/);
      page.once('dialog', d => d.accept());
      await page.locator('#clear-history').click();
      await page.waitForFunction(() => !transferring && !document.querySelector('#history-list').childElementCount);
      assert.deepEqual(await history(), []);
      assert.equal(await page.evaluate(() => Characters.list(Module.FS).length), 1);
      console.log(browserName, 'PASS • automatic backups, rotation rollback, reload, missing-only restore and clear');
    }
    const upload = async result => {
      await page.locator('#upload').setInputFiles(backup);
      await page.waitForFunction(() => !transferring && !saves.pending);
      assert.match(await page.locator('#result').innerText(), result);
    };
    if (!recovery) await upload(/已加入 1 个角色/);
    await upload(/本地已有全部同名角色/);
    await page.locator('#refresh').click();
    await page.waitForLoadState('domcontentloaded');
    await boot();
    const restored = lines.length;
    await key('Enter');
    await waitLog(/Updating zone name.*巨魔沼泽/, restored);
    await wait(630);
    await screen('08-restored');
    await step(forward);
    await step(reverse);
    await key('Control+s');
    await saved();
    const changing = lines.length;
    await key('Shift+Period');
    await waitLog(/LEVEL_FIRST_FRAME zone=wilderness/, changing);
    await wait(570);
    await saved(['zone-trollmire.teaz']);
    await screen('09-world');
    if (process.argv.includes('--cadence')) {
      // Level 1 characters can die during 60 turns at a randomly guarded
      // entrance. Walk to Derth and measure on its fixed quiet west road.
      const travel = async (keyCode, zone) => {
        const before = lines.length;
        await key(keyCode);
        await waitLog(new RegExp('LEVEL_FIRST_FRAME zone=' + zone), before);
        await wait(550);
        await saved();
        await page.waitForFunction(() => scene === 2 && !saves.pending);
      };
      // Trollmire (28,13) to Derth (25,17) on the Age of Ascendancy map.
      for (let i = 0; i < 3; ++i) await key('ArrowLeft');
      for (let i = 0; i < 4; ++i) await key('ArrowDown');
      await travel('Shift+Comma', 'town-derth');
      await screen('09a-derth');
      await clickTool(page, 'files');
      const download = page.waitForEvent('download');
      await page.locator('#export').click();
      await (await download).saveAs(path.join(out, 'derth.te4web'));
      await key('Escape');
      for (const period of [200, 167, 140]) {
        const begin = lines.length;
        const times = [];
        // Keep the clock independent of how quickly a turn is resolved.
        for (let i = 0; i < 20; ++i) {
          const start = performance.now();
          times.push(start);
          const at = lines.length;
          await page.keyboard.press(i % 2 ? 'ArrowLeft' : 'ArrowRight', {delay:40});
          await wait(Math.max(0, period - (performance.now() - start)));
          const actions = lines.slice(at).filter(line => moveRE.test(line));
          assert.equal(actions.length, 1, 'expected one step at ' + period + ' ms, press ' + (i+1));
          assert.deepEqual(actions[0].match(moveRE).slice(1,5).map(Number),
            [i % 2, 20, 1 - i % 2, 20], 'wrong position or blocked movement');
        }
        await wait(300);
        assert.equal(lines.slice(begin).filter(line => moveRE.test(line)).length, 20, 'delayed extra action');
        const actual = (times.at(-1) - times[0]) / (times.length - 1);
        console.log(browserName, 'PASS', actual.toFixed(1), 'ms per key, 20/20 steps in Derth');
      }
      await travel('Shift+Period', 'wilderness');
      for (let i = 0; i < 4; ++i) await key('ArrowUp');
      for (let i = 0; i < 3; ++i) await key('ArrowRight');
    }
    const returning = lines.length;
    await key('Shift+Comma');
    await waitLog(/LEVEL_FIRST_FRAME zone=trollmire/, returning);
    await wait(420);
    await saved(['zone-wilderness.teaz']);
    await screen('10-returned');
    if (offline) {
      const damage = () => page.evaluate(async () => {
        const name = (await caches.keys()).find(key => key.includes(':pack:'));
        const cache = await caches.open(name);
        const [request] = await cache.keys();
        await cache.put(request, new Response('truncated'));
      });
      // A user must opt in. Cache cleanup must not touch other caches on this origin.
      await page.evaluate(() => caches.open('unrelated-cache').then(() => true));
      assert.ok(await page.evaluate(async () => !(await navigator.serviceWorker.getRegistration())));
      await clickTool(page, 'files');
      // The worker fetches the shell over the network, including the Wasm
      // binary. A previously cached pack should be verified and reused.
      const downloaded = [];
      const observe = request => downloaded.push(request.url());
      page.context().on('request',observe);
      const installing = performance.now();
      await page.locator('#cache-game').click();
      await page.waitForSelector('#cache-game:enabled',{timeout:downloadTimeout});
      page.context().off('request',observe);
      assert.match(await page.locator('#offline-state').innerText(), /离线包已就绪/);
      assert.ok(!downloaded.some(u => u.startsWith(url+'assets.bin')));
      console.log(browserName, 'offline package ready in', Math.round(performance.now()-installing), 'ms');
      await page.waitForFunction(() => Boolean(navigator.serviceWorker.controller));
      assert.equal(await page.evaluate(async () => (await navigator.serviceWorker.getRegistration()).scope), url);
      await screen('13-installed');
      await key('Escape');
      await page.waitForFunction(() => !saves.pending);
      if (recovery) {
        const before = await history();
        await damage();
        await page.reload();
        await boot();
        assert.deepEqual(await history(), before, 'repair changed local backups');
        assert.deepEqual(await page.evaluate(() => Characters.list(Module.FS)), [slot]);
      }
      if (deployed) {
        // Keep the remote server untouched. Only the disposable browser goes offline.
        await page.context().setOffline(true);
        assert.equal(await page.evaluate(() => navigator.onLine), false);
      } else {
        await server.close();
        await assert.rejects(fetch(url), 'HTTP server is still reachable');
      }
      await page.goto('about:blank');
      await page.goto(url + '?debug=1&touch=0');
      await boot();
      const disconnected = lines.length;
      await key('Enter');
      await waitLog(/Updating zone name.*巨魔沼泽/, disconnected);
      await wait(650);
      await step(forward);
      await step(reverse);
      await clickTool(page, 'save');
      await saved(['zone-wilderness.teaz']);
      await screen('14-offline-play');
      const savedCopies = await history();
      if (recovery) {
        // No server this time. Preserve access to the last good local
        // character and both independent copies even if play cannot start.
        await damage();
        await page.reload();
        await page.waitForSelector('#rescue:visible');
        await page.screenshot({path:path.join(out, '14a-broken-pack.png')});
        await page.click('#rescue');
        await page.waitForSelector('#history-list > div:nth-child(2)');
        assert.ok(await page.isHidden('#import') && await page.isHidden('#clear-history'));
        assert.equal(await page.locator('[data-restore]').count(), 0);
        assert.deepEqual(await history(), savedCopies);
        await page.screenshot({path:path.join(out, '14b-rescue.png')});
        const read = async (selector, name) => {
          const download = page.waitForEvent('download');
          await page.locator(selector).first().click();
          const file = path.join(out, name + '.te4web');
          await (await download).saveAs(file);
          await page.waitForFunction(() => !transferring);
          return require('node:zlib').gunzipSync(fs.readFileSync(file));
        };
        const primary = await read('#export', 'rescue-primary');
        const latest = await read('#history-list button', 'rescue-auto');
        assert.ok(primary.length > 5000 && primary.equals(latest));
        assert.ok(primary.includes(Buffer.from('zone-wilderness.teaz')));
        console.log(browserName, 'PASS • offline startup failed, exported matching saves and backups');
      } else await clickTool(page, 'files');
      await page.evaluate(async () => {
        const name = (await caches.keys()).find(name => name.includes(':pack:'));
        window.openPack = await caches.open(name);
        if ((await openPack.keys()).length !== 1) throw new Error('expected one compressed asset pack');
      });
      await page.locator('#cache-game').click();
      await page.waitForSelector('#cache-game:enabled');
      assert.match(await page.locator('#offline-state').innerText(), /离线包已移除/);
      assert.deepEqual(await page.evaluate(() => caches.keys()), ['unrelated-cache']);
      assert.equal(await page.evaluate(async () => (await openPack.keys()).length), 0);
      if (recovery) {
        assert.deepEqual(await page.evaluate(() => Characters.list(Module.FS)), [slot]);
        assert.deepEqual(await history(), savedCopies);
        await page.screenshot({path:path.join(out, '15-uninstalled.png')});
      } else {
        await saved(['zone-wilderness.teaz']);
        await screen('15-uninstalled');
      }
      console.log(browserName, 'PASS • offline install, disconnect, cold navigation, resume, save and remove cache');
    }
    if (recovery && !offline) {
      await step(forward);
      const before = await history();
      // In this disposable page only, make completed archives unavailable
      // for both validity checks. The prior IndexedDB copy must survive.
      await page.evaluate(() => {
        const fs = Module.FS;
        const rename = fs.rename;
        fs.rename = (src, dst) => {
          const result = rename(src, dst);
          if (dst.endsWith('/game.teag')) fs.unlink(dst);
          return result;
        };
      });
      const failing = lines.length;
      await clickTool(page, 'save');
      await waitLog(/\[SAVEFILE PIPE\] Save failed after retry; preserving previous save:.*\bgame$/, failing);
      assert.equal(lines.slice(failing).filter(line =>
        /\[SAVEFILE\] checked validity of type\s+game\s+=> path not found/.test(line)).length, 2,
        'invalid game archive must be retried exactly once');
      await page.waitForSelector('#restart:visible');
      assert.match(await page.locator('#message').innerText(), /未通过校验/);
      assert.ok(await page.evaluate(() => saves.aborted && !saves.pending));
      assert.deepEqual(await history(), before, 'rejected game archive replaced history');
      await screen('11-rejected');
      await page.locator('#restart').click();
      await boot();
      const recovered = lines.length;
      await key('Enter');
      await waitLog(/Updating zone name.*巨魔沼泽/, recovered);
      await wait(650);
      await step(forward);
      await screen('12-recovered');
      console.log(browserName, 'PASS • failed storage export and retry, repeated archive rejection, last good position');
    }
    assert.deepEqual(failures, []);
    console.log(browserName, 'PASS • input, map, movement, inventory, IndexedDB, reload, scaled pointer, backup, restore, world travel');
  } catch (error) {
    if (page) await page.screenshot({path:path.join(out,'failure.png'),timeout:3500}).catch(() => {});
    console.error(lines.slice(-12).join('\n'), '\nSee', logPath);
    throw error;
  } finally {
    if (browser) await browser.close();
    server?.close();
    log.end();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
