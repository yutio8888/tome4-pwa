#!/usr/bin/env node
'use strict';
// Drive the actual game canvas, including Lua dialogs and SDL coordinates.
// Browser UI accelerators need a separate test with a real system keyboard.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {pathToFileURL} = require('node:url');
const {launch, serve, root, clickTool} = require('./driver.cjs');
const birth = require('./desktop-birth.cjs');
const engine = process.argv.includes('firefox') ? 'firefox' : 'chromium';
const portable = process.argv.includes('--standalone');
const out = path.join(root, 'build/web/tests', 'display-' + engine + (portable ? '-file' : ''));
const directory = path.join(root, 'build/web');
fs.mkdirSync(out, {recursive:true});

async function run() {
  const server = portable ? null : serve();
  let browser, page;
  const errors = [], lines = [];
  const wait = ms => page.waitForTimeout(ms);
  const press = key => page.keyboard.press(key);
  const click = selector => page.locator(selector).click();
  const viewport = (width,height) => page.setViewportSize({width,height});
  const shot = async file => {
    assert.deepEqual(errors, []);
    await page.screenshot({path:path.join(out,file+'.png')});
  };
  const sceneIs = value => page.waitForFunction(n => scene === n, value);
  const ready = () => page.waitForFunction(() => running && scene === 0 && !saves.pending);
  async function dimensions(w, h, full = false) {
    await page.waitForFunction(([w,h,full]) => {
      const r = canvas.getBoundingClientRect(), f = frame.getBoundingClientRect();
      return canvas.width === w && canvas.height === h && !!document.fullscreenElement === full &&
        ['width','height','left','top'].every(k => Math.abs(r[k] - f[k]) < 1.1) &&
        document.documentElement.scrollWidth === innerWidth && document.documentElement.scrollHeight === innerHeight;
    }, [w,h,full], {timeout:9000}).catch(async e => {
      console.error('Expected', w, h, full, 'observed', await page.evaluate(() => ({
        window:[innerWidth,innerHeight], scroll:[document.documentElement.scrollWidth,document.documentElement.scrollHeight],
        screen:[canvas.width,canvas.height], rect:canvas.getBoundingClientRect().toJSON(), full:!!document.fullscreenElement
      })));
      throw e;
    });
    await wait(170);
    const actual = await page.evaluate(() => {
      const ctx = canvas.getContext('webgl2');
      return [ctx.drawingBufferWidth, ctx.drawingBufferHeight];
    });
    assert.deepEqual(actual,[w,h]);
    assert.deepEqual(errors, []);
  }
  const create = async (density, width = 1280, height = 800) => {
    await page?.context().close();
    page = await browser.newPage({viewport:{width,height}, deviceScaleFactor:density});
    page.setDefaultTimeout(24000);
    page.on('pageerror', error => errors.push(error.message));
    page.on('console', msg => {
      const text = msg.text();
      if (/Lua Error:|\[COROUTINE\] error|^Aborted|^RuntimeError|^WebGL: INVALID_|^ToME4 |out of memory|Unsupported game size/i.test(text))
        errors.push(text.slice(0,320));
      lines.push(text);
    });
    const url = portable ? pathToFileURL(path.join(directory,'ToME4-1.7.6-OpenArt.html')).href : await server.url;
    await page.goto(url + '?touch=0&debug=1');
    await ready();
  };
  let logStart = 0;
  const log = async pattern => {
    for (let i=0; i<160; i++) {
      if (lines.slice(logStart).some(s => pattern.test(s))) return;
      assert.deepEqual(errors,[]);
      await wait(150);
    }
    throw Error('Missing '+pattern);
  };
  const focus = () => page.waitForFunction(() => document.activeElement === canvas);
  try {
    browser = await launch(engine);
    await create(1);
    await dimensions(1280,800);
    assert.ok(await page.evaluate(() => [
      [799,640,1],[1024,639,1],[5121,640,1],[4096,2160,1],
      [1024,640,1.1],[3840,2160,2.76],[1280,800,NaN]
    ].every(args => !Module._te4_browser_resize(...args))));
    const f11 = await page.evaluate(() => ['keydown','keyup'].map(type =>
      canvas.dispatchEvent(new KeyboardEvent(type,{key:'F11',code:'F11',bubbles:true,cancelable:true}))));
    assert.deepEqual(f11,[true,true]);
    await press('Enter');
    await log(/done loading module.*Age of Ascendancy/);
    await wait(720);
    await viewport(1600,900);
    await dimensions(1600,900);
    await shot('birth');
    await viewport(1280,800);
    await dimensions(1280,800);
    await birth({page, log, name:'Window'});
    await shot('map');
    console.log('PASS F11 is unconsumed, birth resize, textbox, play and return');
    await viewport(1920,1080);
    await dimensions(1920,1080);
    await shot('full-hd');
    await page.keyboard.down('Escape');
    await sceneIs(1);
    await page.keyboard.down('Escape');
    await wait(180);
    assert.equal(await page.evaluate(() => scene),1);
    await page.keyboard.up('Escape');
    await sceneIs(1);
    await viewport(1440,900);
    await dimensions(1440,900);
    await shot('game-menu');
    await page.mouse.click(650,504); // In-game Web Settings after re-centring.
    await wait(300);
    await shot('web-settings');
    await press('Escape');
    await sceneIs(2);
    await focus();
    await press('Escape');
    await sceneIs(1);
    await press('F9');
    await sceneIs(2);
    await press('F9');
    await sceneIs(1);
    await press('Escape');
    await sceneIs(2);
    // Resizing below the inventory's layout must leave its input intact.
    await press('i');
    await sceneIs(1);
    const beforeInventoryResize = lines.length;
    const resizeCount = () => lines.slice(beforeInventoryResize)
      .filter(s => s.includes('setResolution: switching')).length;
    await clickTool(page, 'display-button');
    await click('input[name="zoom"][value="150"]');
    await page.waitForFunction(() => desktop.pending && byId('display-status').textContent.includes('待更新'));
    await press('Escape');
    await focus();
    // Each change is far enough apart to expire the CSS resize debounce.
    // Once the inventory closes, apply only the last pending size.
    for (const [w,h] of [[1120,720],[1170,682],[1080,668]]) {
      await viewport(w,h);
      await wait(260);
      assert.deepEqual(await page.evaluate(() => [canvas.width,canvas.height]),[1440,900]);
    }
    assert.equal(resizeCount(),0);
    await shot('inventory');
    await press('F9');
    await sceneIs(2);
    await dimensions(1080,668);
    assert.equal(resizeCount(),1);
    await clickTool(page, 'display-button');
    await click('#display-reset');
    await press('Escape');
    await focus();
    await viewport(1600,900);
    await dimensions(1600,900);
    console.log('PASS Esc/F9, live menu and deferred inventory resize');
    await clickTool(page, 'display-button');
    await page.waitForSelector('#display-options[open]');
    await shot('settings');
    await click('input[name="quality"][value="80"]');
    await dimensions(1280,720);
    await click('input[name="quality"][value="100"]');
    await dimensions(1600,900);
    await click('input[name="zoom"][value="125"]');
    await wait(350);
    await press('Escape');
    await focus();
    await sceneIs(2);
    await shot('zoom');
    // A resized 125% UI is now 1280 x 720 in logical pixels.
    await page.mouse.click(32, 900-35);
    await sceneIs(1);
    await shot('target');
    await press('F9');
    await sceneIs(2);
    console.log('PASS quality change and hit testing on zoomed hotbar');
    if (await page.evaluate(() => document.fullscreenEnabled)) {
      await clickTool(page, 'full');
      // Headed Firefox hands the browser toolbar's space back to the page.
      await page.waitForFunction(() => document.fullscreenElement === frame &&
        canvas.width === innerWidth && canvas.height === innerHeight);
      await dimensions(...await page.evaluate(() => [innerWidth,innerHeight]),true);
      await focus();
      await press('F9');
      await sceneIs(1);
      await shot('full-menu');
      await press('F9');
      await sceneIs(2);
      await page.mouse.move(800,2);
      await click('#full-display');
      await page.waitForSelector('#display-options[open]');
      await shot('full-settings');
      await click('#display-options .close');
      await focus();
      await page.mouse.move(800,2);
      await click('#full-menu');
      await sceneIs(1);
      await press('F9');
      await sceneIs(2);
      await page.mouse.move(800,2);
      await click('#exit-full');
      await dimensions(1600,900);
      await focus();
      console.log('PASS page fullscreen, in-game menu, web settings, exit and focus');
    }
    await clickTool(page, 'save');
    await page.waitForFunction(() => !saves.pending && !!saves.lastSave);
    await page.reload();
    await ready();
    await dimensions(1600,900);
    await clickTool(page, 'display-button');
    assert.ok(await page.locator('input[name="zoom"][value="125"]').isChecked());
    await click('#display-reset');
    await click('#display-options .close');
    await focus();
    await press('Enter');
    await sceneIs(2);
    await dimensions(1600,900);
    await shot('reloaded');
    console.log('PASS saved preference, reset and character reload');
    if (engine === 'chromium' && !portable) {
      // Change only the pixel density, like moving a window to a second
      // monitor. ResizeObserver alone won't see this transition.
      const session = await page.context().newCDPSession(page);
      for (const dpr of [1.25,2,1]) {
        const start = lines.length;
        await session.send('Emulation.setDeviceMetricsOverride', {
          width:1600, height:900, deviceScaleFactor:dpr, mobile:false
        });
        await dimensions(1600*dpr,900*dpr);
        assert.ok(lines.slice(start).some(s => s.includes('Updating zone name')), 'stale zone label');
        await page.mouse.click(26,872);
        await sceneIs(1);
        await press('Escape');
        await sceneIs(2);
      }
      await session.detach();
      console.log('PASS monitor density changes without window resize, HUD text redraw and pointer mapping');
    }
    await create(2,1280,800);
    await dimensions(2560,1600);
    await shot('retina');
    logStart = lines.length;
    await press('Enter');
    await log(/done loading module.*Age of Ascendancy/);
    await wait(720);
    await birth({page, log, name:'Retina'});
    await shot('retina-map');
    await page.mouse.click(26,772);
    await sceneIs(1);
    await press('F9');
    await sceneIs(2);
    await viewport(1920,1080);
    await dimensions(3840,2160);
    await clickTool(page, 'display-button');
    await shot('4k');
    await click('input[name="quality"][value="65"]');
    await dimensions(2496,1404);
    await click('#display-reset');
    await dimensions(3840,2160);
    console.log('PASS DPR 2 and 4K, low cost mode and reset');
    await create(1.25,1360,768);
    await dimensions(1700,960);
    await shot('fractional');
    await clickTool(page, 'display-button');
    await click('input[name="zoom"][value="125"]');
    await wait(280);
    await press('Escape');
    await focus();
    await shot('scaled-menu');
    await clickTool(page, 'display-button');
    await click('#display-reset');
    await press('Escape');
    await focus();
    await viewport(2560,1080);
    await dimensions(3200,1350);
    await shot('wide');
    console.log('PASS fractional DPR and ultrawide');
    assert.deepEqual(errors, []);
  } catch (e) {
    await page?.screenshot({path:path.join(out,'failure.png')}).catch(()=>{});
    console.error(errors.slice(0,4));
    throw e;
  } finally {
    fs.writeFileSync(path.join(out,'log.txt'),lines.join('\n'));
    await browser?.close();
    await server?.close();
  }
}
run().catch(e=>{console.error(e);process.exitCode=1;});
