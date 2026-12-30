#!/usr/bin/env node
'use strict';

// Run two complete builds on one disposable origin. Use the game's own
// update checks, the save-and-return flow and an actual browser restart.
const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const {createHash} = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const {root, serve, launchPersistent, openTools} = require('./driver.cjs');
const {addon, zip} = require('./addon-fixtures.cjs');
const createBerserker = require('./mobile-birth.cjs');

const build = path.join(root, 'build/web');
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
function readBuild(id) {
  assert.match(id, /^(site|[a-f0-9]{16})$/, 'Expected site or a local public release ID');
  const dir = id === 'site' ? path.join(build, 'site') : path.join(build, 'public', id);
  const read = name => fs.readFileSync(path.join(dir, name));
  if (id !== 'site') {
    const checks = fs.readFileSync(dir + '.sha256', 'ascii');
    assert.equal(sha256(checks).slice(0, 16), id);
    for (const line of checks.trim().split('\n')) {
      const [digest, file] = line.split('  ');
      assert.equal(path.basename(file), file);
      assert.equal(sha256(read(file)), digest, 'Changed release file ' + file);
    }
  }
  const revision = read('index.html').toString().match(/data-revision="([a-f0-9]{10})"/)[1];
  const shell = read('offline-worker.js').toString().match(/const release = '([a-f0-9]{64})'/)[1];
  const {version, integrity, translation} = JSON.parse(read('assets.json'));
  return {id, dir, revision, shell, translation, pack:'pack:' + version + ':' + integrity};
}

async function run() {
  const rescue = process.argv.includes('--rescue');
  const roundtrip = process.argv.includes('--roundtrip');
  const shaders = process.argv.includes('--shaders');
  assert.ok(!shaders || roundtrip, '--shaders requires --roundtrip from a pre-shader build');
  const args = process.argv.slice(2).filter(arg => !['--rescue','--roundtrip','--shaders'].includes(arg));
  assert.ok(args.length <= 3 && !(roundtrip && rescue),
    'Usage: upgrade.cjs [chromium|firefox] [from [to]] [--rescue|--roundtrip [--shaders]]');
  const [browser = 'chromium', from = 'site', to] = args;
  assert.ok(['chromium','firefox'].includes(browser));
  const old = readBuild(from);
  // With no history available, exercise a shell-only upgrade from the
  // local site to its public build, sharing exactly the same asset pack.
  const next = readBuild(to || path.basename(execFileSync('python3', ['-B','web/public.py'],
    {cwd:root, encoding:'utf8'}).trim()));
  assert.notEqual(old.revision, next.revision, 'Choose two different builds');
  if (from === 'site' && !to) assert.equal(old.pack, next.pack);
  const suffix = rescue ? '-rescue' : shaders ? '-shaders' : roundtrip ? '-roundtrip' : '';
  const out = path.join(build, 'tests', browser + '-upgrade', old.id + '-' + next.id + suffix);
  fs.mkdirSync(out, {recursive:true});
  const tmp = fs.mkdtempSync(path.join(out, 'run-'));
  const base = path.join(tmp, 'www');
  fs.mkdirSync(base);
  fs.writeFileSync(path.join(base, 'index.html'), 'Outside game scope');
  const publish = release => {
    fs.symlinkSync(release.dir, path.join(base, 'stage'), 'dir');
    fs.renameSync(path.join(base, 'stage'), path.join(base, 'tome4'));
  };
  const probe = addon('upgradeprobe');
  if (shaders) probe['hooks/load.lua'] += '\n' + fs.readFileSync(path.join(__dirname, 'shader-upgrade.lua'), 'utf8');
  const sample = zip(probe);
  const errors = [], lines = [];
  let server, context, page, url;
  const open = async offline => {
    context = await launchPersistent(browser, tmp, {
      offline, viewport:{width:884,height:430}, hasTouch:true, isMobile:browser === 'chromium'
    });
    page = context.pages()[0] || await context.newPage();
    page.setDefaultTimeout(30000);
    page.on('pageerror', e => errors.push(e.message));
    page.on('crash', () => errors.push('Browser page crashed'));
    page.on('console', message => {
      const text = message.text();
      if (/Lua Error:|\[COROUTINE\] error|^Aborted|^RuntimeError|^WebGL: INVALID_/.test(text)) errors.push(text);
      if (/QA hook |done loading module|LEVEL_FIRST_FRAME|Actor:move.*渡鸦/.test(text)) lines.push(text);
    });
    context.on('request', r => {
      if (r.method() !== 'GET' || !(r.url().startsWith(url) || /^(data|blob):/.test(r.url())) ||
          /\.(?:tar\.gz|teaac?|te4web)($|\?)/.test(r.url())) errors.push(r.url());
    });
    await page.goto(url + '?touch=1&debug=1');
  };
  const tap = async (x,y) => {
    await page.touchscreen.tap(x,y);
    await page.waitForTimeout(330);
  };
  const log = async (pattern, start = 0) => {
    for (let i = 0; i < 200; i++) {
      assert.deepEqual(errors, []);
      const line = lines.slice(start).find(s => pattern.test(s));
      if (line) return line;
      await page.waitForTimeout(100);
    }
    throw new Error('Missing game event ' + pattern);
  };
  const snap = name => page.screenshot({path:path.join(out, name + '.png')});
  const menu = async release => {
    await page.waitForFunction(id => document.documentElement.dataset.revision === id &&
      (document.querySelector('#panel')?.dataset.failed ||
        typeof running !== 'undefined' && running && scene === 0 && addons.reachedMenu &&
        !saves.pending && !automatic.busy), release.revision);
    assert.ok(!await page.locator('#panel').getAttribute('data-failed'), await page.locator('#message').innerText());
    await page.waitForTimeout(430);
    assert.equal(await page.locator('#revision').textContent(), release.revision);
    assert.deepEqual(errors, []);
  };
  const cache = async (...releases) => {
    const names = await page.evaluate(() => caches.keys());
    const prefix = 'te4-web:' + url + ':';
    const expected = new Set(releases.flatMap(r => [prefix + r.shell, prefix + r.pack]));
    assert.deepEqual(names.sort(), [...expected].sort());
  };
  const saved = () => page.waitForFunction(() => !saves.pending && saves.lastSave &&
    !saves.failure && !automatic.busy && !automatic.error);
  const blockedWindow = async () => {
    const other = await context.newPage();
    await other.goto(url);
    await other.waitForSelector('#restart:visible');
    assert.match(await other.locator('#message').textContent(), /另一个标签页/);
    assert.ok(await other.locator('#rescue').isHidden());
    await page.bringToFront();
    return other;
  };
  const snapshot = async () => {
    const result = await page.evaluate(async () => {
      const hash = async blob => Array.from(new Uint8Array(
        await crypto.subtle.digest('SHA-256', await blob.arrayBuffer())
      ), n => n.toString(16).padStart(2,'0')).join('');
      const archive = await Characters.pack(Module.FS);
      const history = await Promise.all((await copies.list()).map(async entry =>
        ({...entry, hash:await hash(await copies.read(entry.id))})));
      return {
        slots:Characters.list(Module.FS), bytes:archive.size, hash:await hash(archive), history,
        dependencies:[...Characters.addonIds(Module.FS)],
        addon:await hash(await addons.store.read('addon:tome:upgradeprobe'))
      };
    });
    assert.equal(result.slots.length, 1);
    assert.deepEqual(result.dependencies.sort(), old.translation ? ['chn-mod','upgradeprobe'] : ['upgradeprobe']);
    assert.equal(result.addon, sha256(sample));
    assert.equal(result.history[0]?.hash, result.hash, 'latest automatic backup differs from the campaign');
    return result;
  };
  const returnToMenu = async release => {
    await tap(853,30);
    await tap(391,304);
    await tap(370,240);
    await menu(release);
    await saved();
    const data = await snapshot();
    assert.equal(data.history.length, 2);
    return data;
  };
  const resume = async (phase = 'restored') => {
    const start = lines.length;
    await tap(425,94);
    await log(/QA hook tome upgradeprobe/, start);
    if (shaders) await log(new RegExp('QA hook shader ' + phase), start);
    await page.waitForFunction(() => scene === 2 && !saves.pending);
    assert.deepEqual(await page.evaluate(() => [...addons.loaded.get('tome')].sort()),
      old.translation ? ['chn-mod','upgradeprobe'] : ['upgradeprobe']);
    await page.waitForTimeout(500);
  };
  const movement = /Actor:move.*渡鸦\s+move from\s+(\d+)\s+(\d+)\s+to\s+(\d+)\s+(\d+)/;
  const step = async () => {
    // The entrance has several possible exits depending on map generation.
    for (const [x,y,rx,ry] of [[125,358,39,358],[81,397,81,314],[81,314,81,397],
      [124,398,38,314],[124,314,38,398]]) {
      const start = lines.length;
      await tap(x,y);
      const m = lines.slice(start).find(line => movement.test(line))?.match(movement);
      if (m && (m[1] !== m[3] || m[2] !== m[4])) {
        return {from:m.slice(1,3), to:m.slice(3,5), forward:[x,y], back:[rx,ry]};
      }
    }
    throw new Error('Could not leave the entrance');
  };
  const checkStep = async (key, from, to) => {
    const start = lines.length;
    await tap(...key);
    const moved = (await log(movement, start)).match(movement);
    assert.deepEqual(moved.slice(1,3), from, 'changed position after loading');
    assert.deepEqual(moved.slice(3,5), to, 'unexpected destination');
  };
  const switchAtMenu = async (release, expected) => {
    await context.setOffline(true);
    publish(release);
    await context.setOffline(false);
    await menu(release);
    await cache(release);
    assert.deepEqual(await snapshot(), expected);
  };

  try {
    publish(old);
    server = serve(base);
    url = await server.url + 'tome4/';
    await open(false);
    await menu(old);
    await openTools(page);
    await page.locator('#files').tap();
    await page.locator('#cache-game').tap();
    await page.waitForFunction(() => navigator.serviceWorker.controller &&
      document.querySelector('#cache-game').dataset.installed === 'true');
    await cache(old);
    await page.locator('#archive .close').tap();
    await openTools(page);
    await page.locator('#addons').tap();
    await page.locator('#addon-picker').setInputFiles({name:'probe.teaa',
      mimeType:'application/octet-stream', buffer:sample});
    await page.locator('#addon-confirm').tap();
    await Promise.all([page.waitForEvent('domcontentloaded'), page.locator('#addon-restart').tap()]);
    await menu(old);
    await tap(402,116);
    await log(/done loading module.*Age of Ascendancy/);
    await page.waitForTimeout(850);
    await log(/QA hook tome upgradeprobe/);
    await createBerserker({page, tap, log, name:'渡鸦'});
    await tap(853,30);
    await tap(385,87);
    await saved();
    const playing = await snapshot();
    console.log(browser, 'saved on', old.revision, playing.hash);

    let other;
    if (!rescue) {
      // Reconnect during play. Even a manual request must wait until the
      // player has saved and returned to an idle menu.
      await context.setOffline(true);
      publish(next);
      await context.setOffline(false);
      await page.waitForFunction(() => document.querySelector('#check-update').textContent === '立即更新');
      await cache(old, next);
      if (await page.evaluate(() => !!Module.webSetting)) await openTools(page);
      else {
        await tap(853,30);
        await tap(385,123);
      }
      await page.locator('#files').tap();
      await page.locator('#check-update').tap();
      assert.match(await page.locator('#update-state').textContent(), /回到主菜单/);
      await snap('01-deferred');
      await page.locator('#archive .close').tap();
      await page.waitForFunction(() => scene === 2);
      assert.deepEqual(await snapshot(), playing);
      // Keep another real client open through the menu transition. It must
      // neither open the profile nor let the waiting worker take control.
      other = await blockedWindow();
    }
    let before = await returnToMenu(old);
    if (rescue) {
      // The installed version can no longer start. Leave the recovery
      // page open for backup and let the player opt into a verified update.
      fs.renameSync(path.join(base, 'tome4'), path.join(base, 'unavailable'));
      assert.ok(await page.evaluate(key => caches.delete(key), 'te4-web:' + url + ':' + old.pack));
      await page.reload();
      await page.waitForSelector('#rescue:visible');
      assert.match(await page.locator('#message').innerText(), /连接原站点/);
      await page.locator('#rescue').tap();
      assert.ok(await page.locator('#export').isEnabled());
      assert.deepEqual(await snapshot(), before);
      // Let the startup check finish before reconnecting. A click on an
      // already-updated button would itself authorize an immediate reload.
      await page.waitForSelector('#check-update:enabled');
      await context.setOffline(true);
      publish(next);
      await context.setOffline(false);
      await page.waitForFunction(() => document.querySelector('#check-update').textContent === '立即更新');
      await page.waitForTimeout(2000);
      assert.ok(await page.evaluate(() => startupRecovery && !running && document.querySelector('#archive').open));
      assert.match(await page.locator('#update-state').innerText(), /下载角色备份/);
      await snap('02-rescue');
      const [download] = await Promise.all([page.waitForEvent('download'), page.locator('#export').tap()]);
      assert.equal(sha256(fs.readFileSync(await download.path())), before.hash, 'recovery backup differs');
      // A failed boot still owns the loaded profile. The player must be
      // able to finish exporting after the other tab goes away.
      other = await blockedWindow();
      await page.locator('#check-update').tap();
      await page.waitForFunction(() => document.querySelector('#update-state').textContent.includes('其他游戏窗口'));
      await other.close();
      await page.waitForTimeout(2000);
      assert.ok(await page.evaluate(() => startupRecovery && document.querySelector('#archive').open));
      assert.deepEqual(await snapshot(), before);
      await page.locator('#check-update').tap();
    } else {
      await page.waitForFunction(() => document.querySelector('#update-state').textContent.includes('其他游戏窗口'));
      await snap('02-menu');
      console.log(browser, 'deferred until saved and alone', before.hash);
      await other.close();
    }
    await menu(next);
    await cache(next);
    assert.deepEqual(await snapshot(), before);
    await snap('03-upgraded');

    // Rollback must load a save actually written by the new game. Save
    // once more on the previous release before returning to the new one.
    let rollback;
    if (roundtrip) {
      await resume('prepared');
      const move = await step();
      const newer = await returnToMenu(next);
      assert.notEqual(newer.hash, before.hash);
      assert.deepEqual(newer.history[1], before.history[0]);
      await switchAtMenu(old, newer);
      await resume('rollback');
      await snap('03a-rollback');
      await checkStep(move.back, move.to, move.from);
      const older = await returnToMenu(old);
      assert.notEqual(older.hash, newer.hash);
      assert.deepEqual(older.history[1], newer.history[0]);
      await switchAtMenu(next, older);
      await snap('03b-reinstalled');
      rollback = {initial:before, newer, move};
      before = older;
      console.log(browser, 'rollback PASS', next.revision, '→', old.revision, '→', next.revision);
    }

    // Only the on-disk profile survives. Also stop the server to rule out
    // a browser's online fallback, including in its worker process.
    await page.goto('about:blank');
    await context.close();
    context = null;
    await server.close();
    server = null;
    await assert.rejects(fetch(url));
    await open(true);
    await menu(next);
    assert.ok(await page.evaluate(() => !!navigator.serviceWorker.controller));
    await cache(next);
    assert.deepEqual(await snapshot(), before);
    await resume();
    await snap('04-offline');
    const move = rollback?.move || await step();
    if (rollback) await checkStep(move.forward, move.from, move.to);
    await tap(853,30);
    await tap(385,87);
    await saved();
    const after = await snapshot();
    assert.notEqual(after.hash, before.hash, 'offline movement did not reach the archive');
    assert.deepEqual(after.history[1], before.history[0]);
    await page.reload();
    await menu(next);
    assert.deepEqual(await snapshot(), after);
    await resume();
    await checkStep(move.back, move.to, move.from);
    assert.deepEqual(errors, []);
    const report = {browser, rescue, from:old.revision, to:next.revision, sharedPack:old.pack === next.pack,
      before, after, position:move.to, rollback};
    fs.writeFileSync(path.join(out, 'checks.json'), JSON.stringify(report, null, 2) + '\n');
    console.log(browser, 'upgrade PASS', old.revision, '→', next.revision,
      '• archive, add-on, two backups, offline restart, movement, save and reload');
  } catch (error) {
    console.error(errors, lines.slice(-5));
    await page?.screenshot({path:path.join(out, 'failure.png'), timeout:3000}).catch(() => {});
    throw error;
  } finally {
    await context?.close();
    await server?.close();
    fs.rmSync(tmp, {recursive:true, force:true, maxRetries:3});
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
