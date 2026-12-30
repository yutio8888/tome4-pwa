#!/usr/bin/env node
'use strict';
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const {pathToFileURL} = require('node:url');
const {root, serve, launch, deployedUrl, openTools} = require('./driver.cjs');
const {requestedRate, save30fps} = require('./cadence.cjs');
const {zip, manifest, addon, collection} = require('./addon-fixtures.cjs');

const file = (name, files) => ({name, mimeType:'application/octet-stream', buffer:zip(files)});
const mod = file('local copy (2).teaa', addon('sundial'));
const fastPaths = process.argv.includes('--fast-paths');
const unlocks = process.argv.includes('--unlocks');
const mobileActions = process.argv.includes('--mobile-actions');
const turns = process.argv.includes('--turns');
const soak = process.argv.includes('--soak');
const travel = process.argv.includes('--travel');
const levels = process.argv.includes('--levels');
const keyboard = process.argv.includes('--keyboard');
const display = process.argv.find(arg => arg.startsWith('--display='))?.split('=')[1];
const quality = process.argv.find(arg => arg.startsWith('--quality='))?.split('=')[1];
const revision = addon('sundial', 'addon_version = {1,0,1}\n');
for (const [enabled, fixture] of [[fastPaths,'fast_paths'], [fastPaths,'save_snapshot'], [unlocks,'unlocks'],
  [mobileActions,'mobile_actions'], [turns,'turns'], [travel,'travel'], [levels,'levels']]) {
  if (enabled) revision['hooks/load.lua'] += '\n' + fs.readFileSync(path.join(__dirname, fixture + '.lua'), 'utf8');
}
const revised = file('revision.teaa', revision);
const dlc = file('collection.teaac', collection('hourglass'));
const more = file('other.teaa', addon('later', 'requires_addons = {"hourglass"}\n'));
const badBoot = file('boot-test.teaa', {
  'init.lua':manifest('boottest', 'boot'),
  'hooks/load.lua':'error("QA intentional boot failure")'
});

async function run() {
  const portable = process.argv.includes('--standalone');
  const remote = deployedUrl(portable);
  const translation = process.argv.includes('--translation');
  const graphics = process.argv.includes('--gfx');
  const seams = process.argv.includes('--seams');
  const deflate = process.argv.includes('--deflate');
  assert.ok(!deflate || seams, '--deflate requires --seams');
  const music = process.argv.includes('--music');
  const sfx = process.argv.includes('--sfx');
  const large = process.argv.includes('--large');
  assert.ok(!large || (graphics && !remote), '--large is for a local --gfx run');
  const browserName = process.argv.includes('firefox') ? 'firefox' : 'chromium';
  const rate = requestedRate();
  const fps = process.argv.includes('--fps=30') ? 30 : 60;
  assert.ok(!rate || (turns || travel) && browserName === 'firefox',
    '--raf requires firefox with --turns or --travel');
  assert.ok(process.argv.every(arg => !arg.startsWith('--fps') || ((turns || travel) && arg === '--fps=30')),
    'Use --fps=30 with --turns or --travel');
  const gameplay = fastPaths || unlocks || mobileActions || turns || travel || levels;
  assert.ok(!soak || turns || travel, 'Use --soak with --turns or --travel');
  assert.ok(!keyboard || travel, 'Use --keyboard with --travel');
  assert.ok(display === undefined || keyboard && ['1080','2160'].includes(display),
    'Use --display=1080 or --display=2160 with --travel --keyboard');
  assert.ok(quality === undefined || display && ['80','65'].includes(quality),
    'Use --quality=80 or --quality=65 with --display');
  const desktop = keyboard || seams || (browserName === 'firefox' && !gameplay);
  const forceTouch = !desktop && browserName === 'firefox';
  const media = [graphics, music, sfx, seams].filter(Boolean).length;
  assert.ok(media <= 1, 'Choose one of --music, --sfx, --gfx or --seams');
  assert.ok(!gameplay || !media, 'Gameplay probes require the add-on scenario');
  assert.ok([turns, travel, levels, mobileActions].filter(Boolean).length <= 1,
    'Choose one wait-button scenario, --turns, --travel, --levels or --mobile-actions');
  const server = portable || remote ? null : serve(process.env.WEB_SITE);
  const scenario = translation ? 'translation' : seams ? 'seams' : graphics ? 'gfx' : music ? 'music' : sfx ? 'sfx' :
    turns ? 'turns' : travel ? 'travel' : levels ? 'levels' : 'addons';
  const out = path.join(root, 'build/web/tests', (remote ? 'deployed-' : '') +
    scenario + '-' + browserName + (forceTouch && !turns && !travel && !levels ? '-touch' : '') +
    (keyboard ? '-keyboard' : '') + (display ? '-' + display + 'p' : '') +
    (quality ? '-q' + quality : '') + (soak ? '-soak' : '') +
    (rate ? '-' + rate + 'hz' : '') + (fps === 30 ? '-30fps' : '') +
    (portable ? '-file' : '') + (large ? '-large' : '') + (deflate ? '-deflate' : ''));
  fs.mkdirSync(out, {recursive:true});
  let browser, page;
  try {
    const url = portable ? pathToFileURL(path.join(root, 'build/web/ToME4-1.7.6-OpenArt.html')).href :
      remote || await server.url;
    browser = await launch(browserName, rate);
    const viewport = desktop ? {width:1280, height:translation || keyboard || seams ? 800 : 720} : {width:884, height:430};
    page = await browser.newPage(desktop ? {viewport, deviceScaleFactor:display === '2160' ? 2 : 1} :
      {isMobile:!forceTouch, hasTouch:true, viewport});
    page.setDefaultTimeout(remote || large ? 120000 : 30000);
    const errors = [], lines = [], prompts = [];
    let expectedBootError = false;
    page.on('pageerror', e => errors.push(e.message));
    page.on('console', msg => {
      const line = msg.text();
      if (expectedBootError && /Lua Error: .*boottest.*QA intentional boot failure/.test(line)) {
        expectedBootError = false;
        return;
      }
      if (/Lua Error:|\[COROUTINE\] error|^Aborted|^RuntimeError|^WebGL: INVALID_|^Music unavailable/.test(line)) {
        if (!errors.length) console.error(line);
        if (errors.length < 5) errors.push(line);
      }
      if (/QA hook |QA gfx |QA pace |Tileset: |done loading module|LEVEL_FIRST_FRAME/.test(line)) lines.push(line);
    });
    page.context().on('request', req => {
      if (req.method() !== 'GET' || !(req.url().startsWith(url) || /^(data|blob):/.test(req.url())) ||
          /\.(?:teaac?|team|teae|ogg)($|[?#])/i.test(req.url())) errors.push([req.method(), req.url()]);
    });
    page.on('dialog', async dialog => {
      const next = prompts.shift();
      if (!next || !next.pattern.test(dialog.message())) errors.push(dialog.message());
      if (next?.ok) await dialog.accept();
      else await dialog.dismiss();
    });

    const wait = ms => page.waitForTimeout(ms);
    const log = async (pattern, from = 0) => {
      for (let i = 0; i < 300; i++) {
        assert.deepEqual(errors, []);
        const line = lines.slice(from).find(line => pattern.test(line));
        if (line) return line;
        await wait(100);
      }
      throw Error('Missing ' + pattern + ' in ' + lines.slice(-6).join('\n'));
    };
    const snap = name => page.screenshot({path:path.join(out, name + '.png')});
    const click = selector => desktop ? page.locator(selector).click() : page.locator(selector).tap();
    const tap = async (x, y) => { await page.touchscreen.tap(x, y); await wait(330); };
    const ready = async () => {
      await page.waitForFunction(() => running && scene === 0 && !saves.pending);
      await wait(360);
      assert.deepEqual(errors, []);
    };
    const tool = async selector => {
      await openTools(page);
      await click(selector);
    };
    const result = () => page.locator('#addon-result').textContent();
    const rows = () => page.locator('#addon-list li').count();
    const stored = () => page.evaluate(async () => (await addons.store.list()).map(item =>
      [item.id, item.version, item.enabled]));
    const select = async (...files) => {
      const [chooser] = await Promise.all([page.waitForEvent('filechooser'), click('#addon-select')]);
      assert.ok(chooser.isMultiple());
      await chooser.setFiles(files);
      await page.waitForSelector('#addon-review');
    };
    const finish = async selector => {
      await click(selector);
      await page.waitForFunction(() => !addons.busy && !addons.selected.length);
    };
    const apply = () => finish('#addon-confirm');
    const restart = async (expectDialog = false) => {
      await Promise.all([page.waitForEvent('domcontentloaded'), click('#addon-restart')]);
      // Only an unobstructed main menu is a safe update point. An add-on
      // error deliberately leaves the game at the dialog scene instead.
      if (expectDialog) {
        await page.waitForFunction(() => running && scene === 1 && !saves.pending);
        assert.ok(await page.evaluate(() => !addons.reachedMenu));
        assert.deepEqual(errors, []);
      } else await ready();
    };
    const installed = [['sundial', '1.0.0', true], ['hourglass', '1.0.0', true]];
    const noMount = () => page.evaluate(() => ['/game/addons','/game/dlcs'].every(dir =>
      Module.FS.readdir(dir).every(file => file === '.' || file === '..')));
    const checkLayout = async () => {
      if (desktop) return;
      for (const size of [{width:320,height:620}, {width:568,height:320}, viewport]) {
        await page.setViewportSize(size);
        const fits = await page.evaluate(() =>
          ['addon-manager','addon-body','addon-bottom'].every(id => {
            const box = document.getElementById(id);
            return box.scrollWidth <= box.clientWidth;
          }));
        assert.ok(fits, 'extension dialog at ' + size.width + 'px');
      }
    };
    const query = forceTouch ? '?debug=1&touch=1' : '?debug=1';
    await page.goto(url + query);
    await ready();
    if (!portable && !desktop) {
      await tool('#files');
      await click('#cache-game');
      await page.waitForFunction(() => navigator.serviceWorker.controller &&
        document.getElementById('cache-game').dataset.installed === 'true');
      await click('#archive .close');
      await page.context().setOffline(true);
    }
    await tool('#addons');
    assert.equal(await rows(), 0);
    await checkLayout();
    if (translation) {
      await require('./translation.cjs')({page, desktop, prompts, log, wait, snap, tap,
        tool, stored, select, finish, apply, restart});
      assert.deepEqual(prompts, []);
      assert.deepEqual(errors, []);
      return;
    }
    if (media) {
      const test = require(seams ? './seams.cjs' : graphics ? './graphics.cjs' :
        music ? './music.cjs' : './sound-import.cjs');
      await test({page, url, desktop, out, large, deflate, errors, lines, prompts,
        log, wait, snap, click, tap, ready, tool, result, stored, select, finish, apply, restart, checkLayout});
      assert.deepEqual(prompts, []);
      assert.deepEqual(errors, []);
      return;
    }
    await select(mod, dlc);
    await checkLayout();
    await snap('review');
    await click('#addon-cancel');
    assert.equal(await rows(), 0);
    await select(mod, file('broken.teaa', {'init.lua':'while true do end'}));
    await apply();
    assert.match(await result(), /broken\.teaa.*模块/);
    assert.deepEqual(await stored(), []);
    await select(mod, dlc);
    await apply();
    assert.match(await result(), /已导入 2/);
    assert.deepEqual(await stored(), installed);
    assert.deepEqual(await page.evaluate(() => ['/game/addons','/game/dlcs'].map(dir =>
      Module.FS.readdir(dir).filter(name => !name.startsWith('.')))), [['tome-chn-mod'], []]);
    await checkLayout();
    await snap('imported');
    await select(revised);
    prompts.push({pattern:/替换/, ok:false});
    await apply();
    assert.match(await result(), /取消/);
    assert.deepEqual(await stored(), installed);

    // Fail after one file has already been written in the IDB transaction.
    await page.evaluate(() => {
      const put = IDBObjectStore.prototype.put;
      let writes = 0;
      IDBObjectStore.prototype.put = function(...args) {
        if (this.name === 'files' && ++writes === 2) {
          IDBObjectStore.prototype.put = put;
          throw new DOMException('Full', 'QuotaExceededError');
        }
        return put.apply(this, args);
      };
    });
    await select(revised, more);
    prompts.push({pattern:/替换/, ok:true});
    await apply();
    assert.match(await result(), /空间不足/);
    assert.deepEqual(await stored(), installed);
    assert.deepEqual(Buffer.from(await page.evaluate(async () =>
      [...new Uint8Array(await (await addons.store.read('addon:tome:sundial')).arrayBuffer())])), mod.buffer);
    await select(revised);
    prompts.push({pattern:/替换/, ok:true});
    await apply();
    installed[0][1] = '1.0.1';
    assert.deepEqual(await stored(), installed);
    if (fps === 30) await save30fps(page);
    await restart();
    assert.ok(lines.some(line => line.includes('QA hook boot hourglass')));
    assert.deepEqual(await page.evaluate(() => ['/game/addons/tome-sundial.teaa','/game/dlcs/hourglass.teaac']
      .map(path => Module.FS.stat(path).size)), [revised.buffer.length, dlc.buffer.length]);
    console.log(browserName, 'PASS import, review, failure rollback, replacement, boot hook');

    if (!desktop || keyboard) {
      if (keyboard) await page.keyboard.press('Enter');
      else await tap(402,116);
      await log(/done loading module.*Age of Ascendancy/);
      await wait(850);
      await log(/QA hook tome sundial/);
      await log(/QA hook tome hourglass/);
      if (fastPaths) {
        console.log(await log(/QA hook fast paths PASS/));
        console.log(await log(/QA hook save snapshot PASS/));
      }
      if (unlocks) console.log(await log(/QA hook unlocks PASS/));
      if (keyboard) await require('./desktop-birth.cjs')({page, log, name:'Extension'});
      else await require('./mobile-birth.cjs')({page, tap, log, name:'Extension'});
      if (display) {
        await page.setViewportSize({width:1920,height:1080});
        const fitted = h => page.waitForFunction(expected => scene === 2 && canvas.height === expected &&
          canvas.width === expected * 16 / 9 && document.activeElement === canvas, h);
        await fitted(Number(display));
        if (quality) {
          await tool('#display-button');
          await click('input[name=quality][value="' + quality + '"]');
          await click('#display-options .close');
          await fitted(display * quality / 100);
        }
      }
      if (turns || travel || levels) {
        await require('./' + scenario + '.cjs')({page, log, snap, out, fps, rate, keyboard, ready, soak});
        assert.deepEqual(prompts, []);
        assert.deepEqual(errors, []);
        return;
      }
      if (mobileActions) await require('./mobile-actions.cjs')({page, tap, log, lines, snap, tool});
      await tap(853,30);
      await tap(385,87);
      await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
      const save = await page.evaluate(async () => {
        const fs = Module.FS;
        const entries = await Characters.unpack(await Characters.pack(fs));
        return {dependencies:[...Characters.addonIds(fs)].sort(), count:entries.size,
          files:[...entries.values()].flatMap(files => [...files.keys()])};
      });
      assert.deepEqual(save.dependencies, ['chn-mod','hourglass','sundial']);
      assert.equal(save.count, 1);
      assert.ok(save.files.includes('game.teag') && !save.files.some(name => /\.(?:teaac?|team)$/i.test(name)));
      await tool('#addons');
      assert.equal(await page.locator('#addon-list .addon-enabled').allTextContents().then(a => a.join(',')),
        '已加载,已加载');
      assert.ok(await page.locator('#addon-select').isDisabled());
      await snap('loaded');
      await page.reload();
      await ready();
      await tool('#addons');
      await finish('[aria-label="停用 Test hourglass"]');
      assert.match(await page.locator('#addon-required').textContent(), /启用 Test hourglass/);
      await snap('dependency');
      await restart();
      assert.ok(await page.evaluate(() => !Module.FS.analyzePath('/game/dlcs/hourglass.teaac').exists &&
        Characters.list(Module.FS).length === 1));
      await tool('#addons');
      await select(more);
      await apply();
      assert.match(await page.locator('#addon-list').innerText(), /缺少依赖 hourglass/);
      await finish('[aria-label="启用 Test hourglass"]');
      assert.equal(await page.locator('#addon-list .addon-warning').count(), 0);
      await restart();
      await tap(425,94);
      await page.waitForFunction(() => scene === 2);
      assert.deepEqual(await page.evaluate(() => [...addons.loaded.get('tome')].sort()), save.dependencies);
      if (mobileActions) {
        await tap(81,357);
        await log(/QA hook resumed cooldown\s+[1-9]/);
        const cooldown = prefix => lines.find(line => line.includes(prefix)).trim().split(/\s+/).pop();
        assert.equal(cooldown('QA hook resumed cooldown'), cooldown('QA hook cooldown'));
        console.log('PASS bound talent and remaining cooldown preserved on resume');
      }
      await tool('#addons');
      assert.match(await page.locator('#addon-list').innerText(), /本局未加载/);
      console.log('PASS save, portable backup, dependency warning and original add-ons on resume');
    }
    // An error dialog also draws a boot frame. That frame alone must not
    // clear the startup guard, or every reload would invoke the bad hook.
    await page.reload();
    await ready();
    await tool('#addons');
    await select(badBoot);
    await apply();
    expectedBootError = true;
    await restart(true);
    assert.ok(!expectedBootError);
    assert.ok(await page.evaluate(() => !addons.loaded.has('boot') && localStorage.getItem(addons.bootKey) === '1'));
    await page.reload();
    await ready();
    await page.waitForSelector('#addon-safe');
    assert.ok(await noMount());
    assert.ok(await page.evaluate(() => !localStorage.getItem(addons.bootKey)));
    await snap('safe');
    prompts.push({pattern:/停用全部/, ok:true});
    await finish('#addon-disable');
    assert.ok((await stored()).every(row => !row[2]));
    await restart();
    assert.ok(await noMount());
    assert.equal(await page.locator('#addon-manager').isVisible(), false);
    await page.goto(url + query + '&safe=1');
    await ready();
    await page.waitForSelector('#addon-safe');
    prompts.push({pattern:/移除/, ok:true});
    await finish('[aria-label="移除 Test hourglass"]');
    if (!desktop) assert.match(await page.locator('#addon-required').textContent(), /重新导入 hourglass/);
    assert.ok(await page.evaluate(async () => !(await addons.store.read('dlc:tome:hourglass'))));
    await restart();
    assert.equal(new URL(page.url()).searchParams.has('safe'), false);
    assert.equal(await page.evaluate(() => Characters.list(Module.FS).length), desktop ? 0 : 1);
    assert.deepEqual(errors, []);
    assert.deepEqual(prompts, []);
    console.log('PASS safe boot, disable, remove, normal restart, local-only requests');
  } catch (error) {
    await page?.screenshot({path:path.join(out, 'failure.png'), timeout:4000}).catch(() => {});
    throw error;
  } finally {
    await browser?.close();
    await server?.close();
  }
}

run().catch(error => {console.error(error); process.exitCode = 1;});
