#!/usr/bin/env node
'use strict';

// Exercise the real Lua menus with pointer input. Do not open panels or
// set preferences through the JS bridge on the player's behalf.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {root, serve, launch, deployedUrl} = require('./driver.cjs');

const engine = process.argv.includes('firefox') ? 'firefox' : 'chromium';
const touch = process.argv.includes('--touch');
const remote = deployedUrl(false);
const out = path.join(root, 'build/web/tests', (remote ? 'deployed-' : '') +
  'web-menu-' + engine + (touch ? '-touch' : ''));
fs.mkdirSync(out, {recursive:true});

async function run() {
  const server = remote ? null : serve(process.env.WEB_SITE);
  const errors = [];
  let browser, page;
  try {
    browser = await launch(engine);
    page = await browser.newPage(touch ?
      {viewport:{width:884,height:430}, hasTouch:true, isMobile:engine === 'chromium'} :
      {viewport:{width:1280,height:800}});
    page.setDefaultTimeout(10000);
    page.setDefaultNavigationTimeout(remote ? 120000 : 30000);
    page.on('pageerror', e => errors.push(e.message));
    page.on('console', msg => {
      if (/Lua Error:|\[COROUTINE\] error|^Aborted|^RuntimeError|^WebGL: INVALID_/.test(msg.text()))
        errors.push(msg.text());
    });
    const wait = ms => page.waitForTimeout(ms);
    const shot = async name => {
      assert.deepEqual(errors, []);
      await page.screenshot({path:path.join(out, name + '.png')});
    };
    const click = async (x, y) => {
      if (touch) await page.touchscreen.tap(x, y);
      else await page.mouse.click(x, y);
      await wait(300);
    };
    const ready = async () => {
      await page.waitForFunction(() => running && scene === 0 && addons.reachedMenu && !saves.pending,
        null, {timeout:remote ? 120000 : 30000});
      await wait(420);
      assert.deepEqual(await page.evaluate(() => [touch, canvas.width, canvas.height, header.offsetHeight,
        toolOpen.hidden, tools.open, frame.offsetHeight === innerHeight]),
        [touch, ...(touch ? [1266,616] : [1280,800]), 0, true, false, true]);
    };
    const menu = async () => {
      await click(...(touch ? [402,186] : [555,174]));
      await page.waitForFunction(() => scene === 1 && toolsInMenu && toolOpen.hidden);
    };
    const select = async row => {
      await click(...(touch ? [382,123 + 36 * row] : [556,378 + 25 * row]));
    };
    const close = async id => {
      const button = page.locator('#' + id + ' .close').first();
      if (touch) await button.tap();
      else await button.click();
      await page.waitForFunction(() => scene === 0 && document.activeElement === canvas && !document.querySelector('dialog[open]'));
    };
    const url = remote || await server.url;
    await page.goto(url + '?debug=1&touch=' + +touch);
    await ready();
    await shot('title');
    for (const [row,id] of [[1,'archive'],[2,'addon-manager'],[3,'archive'],[4,'install-dialog'],[5,'guide']]) {
      await menu();
      if (row === 1) await shot('management');
      await select(row);
      await page.waitForSelector('#' + id + '[open]');
      assert.equal(await page.evaluate(() => scene), 0);
      if (row === 1) assert.ok(await page.locator('#import').isVisible());
      if (row === 2) assert.ok(await page.locator('#addon-select').isEnabled());
      if (row === 3) assert.ok(await page.locator('#updates:visible, #offline:visible').count() > 0);
      await close(id);
    }
    console.log('PASS title, save import, add-ons, offline updates, install help and guide');
    await menu();
    await select(0);
    await shot('web');
    assert.ok(await page.evaluate(() => !document.querySelector('dialog[open]') && toolsInMenu));
    const row = n => touch ? click(380,93 + 36*n) : click(198,149 + 25*n);
    const checkSound = async enabled => {
      await row(4);
      await page.waitForFunction(expected => effects.enabled === expected, enabled);
    };
    await checkSound(true);
    await checkSound(false);
    await row(0);
    await shot('shader-picker');
    await click(...(touch ? [370,243] : [520,394]));
    await page.waitForFunction(() => shaders.values().quality === 2 && shaders.values().weather === 2 && shaders.changed());
    await row(1);
    await click(...(touch ? [370,193] : [520,369]));
    await page.waitForFunction(() => shaders.values().weather === 1);
    await row(2);
    await shot('brightness');
    if (touch) {
      await click(560,198);
      await click(321,259);
    } else {
      await page.keyboard.press('ArrowUp');
      await page.keyboard.press('Enter');
    }
    const gamma = touch ? 101 : 105;
    await page.waitForFunction(expected => shaders.values().gamma === expected, gamma);
    await page.waitForFunction(() => ime.hidden && document.activeElement === canvas);
    assert.deepEqual(await page.evaluate(() => shaders.current), {quality:1,weather:1,gamma:100});
    await shot('pending');
    await row(3);
    await shot('confirm');
    const nav = page.waitForEvent('domcontentloaded', {timeout:remote ? 120000 : 18000});
    await click(...(touch ? [335,244] : [509,429]));
    await nav;
    await ready();
    assert.deepEqual(await page.evaluate(() => shaders.current), {quality:2,weather:1,gamma});
    console.log('PASS audio toggles, shader preset, independent fog, brightness and confirmed restart');
    await menu();
    // Also enter through the regular Game Options tab strip.
    if (touch) {
      await select(-1);
      await click(282,54);
    } else {
      await select(-2);
      await click(343,124);
    }
    await shot('tab');
    await row(5);
    await page.waitForSelector('#addon-manager[open]');
    assert.ok(await page.locator('#addon-select').isEnabled());
    await close('addon-manager');
    if (await page.evaluate(() => document.fullscreenEnabled)) {
      await menu();
      await select(0);
      await row(touch ? 6 : 8);
      await page.waitForFunction(() => document.fullscreenElement || tools.open);
      // Some browsers need a second, direct DOM gesture.
      if (await page.locator('#tools').isVisible()) await page.locator('#full').click();
      await page.waitForFunction(() => document.fullscreenElement && document.activeElement === canvas);
      await shot('native-fullscreen');
      if (touch) await row(6);
      else await page.locator('#exit-full').click();
      await page.waitForFunction(() => !document.fullscreenElement && document.activeElement === canvas);
      if (touch) await click(730,380);
      else await page.keyboard.press('F9');
      await ready();
      console.log('PASS native fullscreen, exit and input focus');
    }
    if (!touch) {
      await menu();
      await select(0);
      const revision = await page.evaluate(() => Module.webSetting('revision'));
      await page.keyboard.press('Control+Comma');
      await page.locator('#sound').click();
      await page.waitForFunction(v => effects.enabled && Module.webSetting('revision') > v, revision);
      await wait(250);
      await shot('synced');
      await checkSound(false);
      await row(6);
      await shot('resolution');
      await click(525,369);
      await page.waitForFunction(() => desktop.value('quality') === 80);
      await page.keyboard.press('F9');
      await page.waitForFunction(() => scene === 0 && canvas.width === 1024 && canvas.height === 640);
      await page.keyboard.press('Control+Comma');
      await page.waitForSelector('#tools[open]');
      await page.locator('#display-button').click();
      assert.ok(await page.locator('input[name=quality][value="80"]').isChecked());
      assert.equal(await page.locator('#shader-gamma').inputValue(), String(gamma));
      await page.locator('input[name=quality][value="100"]').click();
      await close('display-options');
      await ready();
    }
    console.log('PASS Game Options tab and missing music pack routing' + (touch ? '' : ', resolution, F9 and Ctrl+,'));
    await page.goto(url + '?debug=1&shaders=off&touch=' + +touch);
    await ready();
    await menu();
    await select(0);
    await row(0);
    await page.waitForFunction(() => scene === 1 && !toolsInMenu);
    await shot('forced-off');
    assert.equal(await page.evaluate(() => shaders.current.quality), 0);
    await page.keyboard.press('Control+Comma');
    await page.locator('#display-button').click();
    assert.ok(await page.locator('input[name=shaders][value="1"]').isDisabled());
    if (touch) assert.ok(await page.locator('#display-reset').isHidden());
    else await page.locator('#display-reset').click();
    assert.equal(await page.evaluate(() => JSON.parse(localStorage.getItem(shaders.key)).quality), 2);
    console.log('PASS temporary shader override leaves the saved preset intact');
    assert.deepEqual(errors, []);
  } catch (error) {
    if (page) await page.screenshot({path:path.join(out, 'failure.png')}).catch(() => {});
    if (errors.length) console.error(errors.slice(-5));
    throw error;
  } finally {
    await browser?.close();
    await server?.close();
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
