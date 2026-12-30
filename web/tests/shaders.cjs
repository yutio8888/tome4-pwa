#!/usr/bin/env node
'use strict';
// Test the packaged Wasm game, including actual program binds and pixel output.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {root, serve, launch, deployedUrl, clickTool} = require('./driver.cjs');
const {addon, zip} = require('./addon-fixtures.cjs');
const birth = require('./desktop-birth.cjs');
const engine = process.argv.includes('firefox') ? 'firefox' : 'chromium';
const touch = process.argv.includes('--touch');
const quality = Number(process.argv.find(a => a.startsWith('--quality='))?.split('=')[1] ?? 1);
assert.ok([0,1,2].includes(quality));
const remote = deployedUrl(false);
const out = path.join(root, 'build/web/tests', (remote ? 'deployed-' : '') + 'shaders-' + engine + '-' + (touch ? 'touch' : quality));
fs.mkdirSync(out, {recursive:true});

function fixture() {
  const files = fs.readdirSync(path.join(root,'game/modules/tome/data/gfx/shaders'), {recursive:true});
  const names = files.filter(f => f.endsWith('.frag')).map(f => JSON.stringify(f.slice(0,-5))).sort();
  const hook = addon('shaders');
  hook['hooks/load.lua'] = fs.readFileSync(path.join(__dirname,'shaders.lua'),'utf8')
    .replace('--[[FRAGMENTS]]', names.join(','));
  return {name:'tome-shaders.teaa', mimeType:'application/octet-stream', buffer:zip(hook)};
}

// Record draws, not just successful compiles. Never change the WebGL result.
function observe() {
  const names = new WeakMap();
  window.trace = {draws:{}, programs:[]};
  let current, size;
  const proto = WebGL2RenderingContext.prototype;
  for (const key of ['shaderSource', 'attachShader', 'linkProgram', 'useProgram', 'drawElements', 'viewport']) {
    const original = proto[key];
    proto[key] = function(...args) {
      const [a,b,w,h] = args;
      if (key === 'shaderSource') names.set(a, b.match(/\/\/ ToME ([^\n]+)/)?.[1]);
      if (key === 'attachShader' && names.has(b)) names.set(a, names.get(b));
      if (key === 'linkProgram' && names.get(a)) trace.programs.push(names.get(a));
      if (key === 'useProgram') current = names.get(a);
      if (key === 'viewport') size = w + 'x' + h;
      if (key === 'drawElements' && current) {
        const label = current + '@' + size;
        trace.draws[label] = (trace.draws[label] || 0) + 1;
      }
      return original.apply(this, args);
    };
  }
}

function pixels() {
  const c = document.createElement('canvas');
  c.width = c.height = 128;
  const ctx = c.getContext('2d');
  ctx.drawImage(canvas, -370, -260);
  const data = ctx.getImageData(0,0,128,128).data;
  return Array.from(data.filter((_,i) => i % 4 === 1));
}

async function run() {
  const server = remote ? null : serve(process.env.WEB_SITE);
  const browser = await launch(engine);
  const lines = [], errors = [];
  let page;
  try {
    const url = (remote || await server.url) + (touch ? '?debug=1&touch=1' : '?debug=1');
    page = await browser.newPage(touch ?
      {viewport:{width:884,height:430}, isMobile:engine === 'chromium', hasTouch:true} :
      {viewport:{width:1280,height:800}});
    page.setDefaultTimeout(remote ? 120000 : 35000);
    await page.addInitScript(observe);
    page.on('pageerror', error => errors.push(error.message));
    page.on('console', message => {
      const line = message.text();
      lines.push(line);
      if (/Lua Error:|\[COROUTINE\] error|^Aborted|^RuntimeError|WebGL: INVALID_|GL_INVALID|context lost|\[WEBGL\]|fatal Shader/i.test(line))
        errors.push(line);
    });
    const wait = ms => page.waitForTimeout(ms);
    const snap = name => page.screenshot({path:path.join(out, name+'.png')});
    const log = async (re, from=0) => {
      for (let i=0; i<360; i++) {
        assert.deepEqual(errors, []);
        const line = lines.slice(from).find(s => re.test(s));
        if (line) return line;
        await wait(100);
      }
      throw Error('Missing ' + re + ' ' + lines.slice(-3));
    };
    const ready = async () => {
      await page.waitForFunction(() => running && scene === 0 && !saves.pending && addons.reachedMenu);
      await wait(350);
    };
    const click = selector => touch ? page.locator(selector).tap() : page.locator(selector).click();
    const select = n => click('input[name=shaders][value="' + n + '"]');
    const key = name => page.keyboard.press(name);
    const restart = async button => {
      await Promise.all([page.waitForEvent('domcontentloaded'), click(button)]);
      await ready();
    };

    await page.goto(url);
    await ready();
    if (touch) {
      const open = async () => {
        await clickTool(page, 'display-button');
        assert.ok(await page.locator('#display-options').isVisible());
        assert.ok(await page.locator('#render-quality').isHidden());
        assert.ok(await page.locator('#display-zoom').isHidden());
      };
      await open();
      await select(2);
      await page.selectOption('#shader-weather', '0');
      for (const [width,height] of [[568,320],[884,430]]) {
        await page.setViewportSize({width,height});
        const layout = await page.locator('#display-options').evaluate(el => el.scrollWidth <= el.clientWidth);
        assert.ok(layout, 'horizontal overflow');
        await snap('touch-'+width);
      }
      await restart('#shader-reload');
      const saved = {quality:2,weather:0,gamma:100};
      assert.deepEqual(await page.evaluate(() => shaders.current), saved);
      await page.goto(url+'&shaders=off');
      await ready();
      assert.equal(await page.evaluate(() => shaders.current.quality), 0);
      assert.deepEqual(await page.evaluate(() => trace.programs), []);
      assert.deepEqual(await page.evaluate(() => JSON.parse(localStorage.getItem(shaders.key))), saved);
      await page.goto(url);
      await ready();
      assert.deepEqual(await page.evaluate(() => shaders.current), saved);
      await open();
      await click('#display-reset');
      await restart('#shader-reload');
      assert.deepEqual(await page.evaluate(() => shaders.current), {quality:1,weather:1,gamma:100});
      assert.deepEqual(errors, []);
      console.log('PASS',engine,'touch settings, safe startup and restore');
      return;
    }
    await clickTool(page, 'addons');
    await page.locator('#addon-picker').setInputFiles(fixture());
    await click('#addon-confirm');
    await page.waitForFunction(() => !addons.busy && !addons.selected.length);
    await restart('#addon-restart');
    const gamma = quality === 2 ? 125 : 100;
    await clickTool(page, 'display-button');
    assert.ok(await page.locator('input[name=shaders][value="1"]').isChecked());
    if (quality !== 1) {
      await select(quality);
      if (quality === 2) {
        await page.locator('#shader-gamma').focus();
        for (let i=0; i<gamma-100; ++i) await key('ArrowRight');
      }
      await snap('apply-'+quality);
      await restart('#shader-reload');
    } else {
      await snap('default');
      await click('#display-options .close');
    }
    assert.deepEqual(await page.evaluate(() => shaders.current), {quality, weather:quality, gamma});
    await page.waitForFunction(() => document.activeElement === canvas);
    await key('Enter');
    await log(/done loading module.*Age of Ascendancy/);
    await wait(760);
    await birth({page,log,name:'Trial'});
    await page.mouse.move(12, 8);
    const step = async n => {
      await page.evaluate(() => { trace.draws = {}; });
      await key('Numpad5');
      const line = await log(new RegExp('QA shader step\\t'+n+'\\t'));
      assert.equal(+line.split('\t')[2], quality);
      assert.equal(+line.split('\t')[4], gamma);
      await wait(440);
      const state = await page.evaluate(() => ({...trace, err:canvas.getContext('webgl2').getError()}));
      assert.equal(state.err, 0);
      assert.equal(new Set(state.programs).size, state.programs.length, 'unexpected recompilation');
      console.log(engine, line, Object.keys(state.draws).join(' '));
      await snap('q'+quality+'-step'+n);
      return state;
    };
    const base = await step(1);
    if (quality === 0) {
      assert.deepEqual(base.programs, []);
      assert.deepEqual((await step(2)).draws, {});
    } else {
      for (const name of ['water', 'unique_glow', 'main_fbo']) assert.ok(base.draws[name+'@1280x800'], name);
      assert.equal(!!base.draws['full_fbo@1280x800'], gamma !== 100);
      const original = await page.evaluate(pixels);
      const expected = Math.round(255 * Math.pow(128/255, 100/gamma));
      assert.ok(original.every(v => Math.abs(v-expected) <= 1), 'gamma calibration: ' + [expected,Math.min(...original),Math.max(...original)]);
      const sizes = quality === 1 ? ['640x400','1280x800'] : ['1280x800','640x400'];
      const fog = [];
      for (let i=0; i<2; ++i) {
        const state = await step(i+2);
        assert.ok(state.draws['weather_vapours@'+sizes[i]]);
        fog.push(await page.evaluate(pixels));
      }
      const delta = fog[0].reduce((v,p,i) => v + Math.abs(p - fog[1][i]), 0) / fog[0].length;
      console.log('Mean green channel difference', delta);
      assert.ok(Math.min(...fog[0]) < expected-24 && delta < 3);
      const effects = await step(4);
      assert.ok(effects.draws['main_fbo/sharpen@1280x800']);
      if (quality === 2) {
        await log(/QA shader library/);
        assert.ok(lines.some(s => s.includes("Not in the browser's built-in shader library")));
        await page.evaluate(() => { trace.draws = {}; });
        await key('r');
        await page.waitForFunction(() => trace.draws['weather_vapours@640x400'] > 0);
        await page.waitForFunction(() => !automatic.busy);
        const before = await page.evaluate(() => trace.draws['weather_vapours@1280x800'] || 0);
        await page.waitForFunction(n => trace.draws['weather_vapours@1280x800'] > n, before);
      }
    }
    await clickTool(page, 'display-button');
    await select(quality === 0 ? 1 : 0);
    assert.ok(await page.locator('#shader-reload').isHidden(), 'never reload a live character');
    await snap('in-game-'+quality);
    assert.deepEqual(errors, []);
    console.log('PASS',engine,'quality',quality,'gamma',gamma);
  } catch (error) {
    await page?.screenshot({path:path.join(out,'error.png')}).catch(() => {});
    throw error;
  } finally {
    fs.writeFileSync(path.join(out,'log.txt'), lines.join('\n'));
    await browser.close();
    await server?.close();
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
