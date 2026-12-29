#!/usr/bin/env node
'use strict';

// Feed a controlled rAF clock to the shipping Wasm main loop. Count actual
// presentation blits without implementing another copy of the C scheduler.
// This checks pacing logic, not the display or the GPU's achievable speed.
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const {root, serve, launch} = require('./driver.cjs');
const {save30fps} = require('./cadence.cjs');

async function sample(rates) {
  const raf = window.requestAnimationFrame.bind(window);
  const callbacks = new Map();
  let clock, handle = 0, blits = 0;
  const proto = WebGL2RenderingContext.prototype;
  const present = proto.blitFramebuffer;
  // Take over after the menu has been presented and the engine has
  // requested a real frame. Other web tests keep the browser clock intact.
  window.requestAnimationFrame = callback => {
    callbacks.set(++handle, callback);
    return handle;
  };
  window.cancelAnimationFrame = id => callbacks.delete(id);
  await new Promise(resolve => raf(() => raf(resolve)));
  clock = performance.now();
  const epoch = Date.now() - clock;
  let correction = 0;
  Date.now = () => Math.floor(epoch + clock) + correction;
  Object.defineProperty(performance, 'now', {value:() => clock, configurable:true});
  proto.blitFramebuffer = function(...args) {
    const result = Reflect.apply(present, this, args);
    if (args[5] > args[7]) ++blits; // final top-down window copy
    return result;
  };

  const result = [];
  for (const hz of rates) {
    // A long gap must re-anchor at the next callback without replaying
    // old frames. Alternate small timing offsets to cover rAF jitter.
    const start = clock + 3000;
    const draws = [];
    for (let i = 0; i < 2*hz; i++) {
      clock = start + i*1000/hz + (i % 2)*0.35;
      // A system clock correction must not suspend the redraw timer.
      correction = hz === 120 && i >= hz ? -1000 : 0;
      blits = 0;
      for (const id of [...callbacks.keys()]) {
        const callback = callbacks.get(id);
        if (callbacks.delete(id)) callback(clock);
      }
      if (blits > 1) throw Error(hz+' Hz: multiple presents for one callback');
      if (blits) draws.push(i);
      if (i % 24 === 23) await new Promise(resolve => setTimeout(resolve, 0));
    }
    const gaps = draws.slice(1).map((n, i) => n - draws[i]);
    result.push({hz, ticks:2*hz, presents:draws.length, first:draws[0], fps:draws.length/2,
      minGap:Math.min(...gaps), maxGap:Math.max(...gaps)});
  }
  return result;
}

async function run() {
  const name = process.argv[2] || 'chromium';
  const out = path.join(root,'build/web/tests',name+'-refresh');
  fs.mkdirSync(out, {recursive:true});
  const server = serve();
  let browser;
  try {
    browser = await launch(name);
    const page = await browser.newPage({viewport:{width:884,height:430},hasTouch:true});
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('console', msg => {
      if (/Lua Error:|\[COROUTINE\] error|^Aborted|^RuntimeError|^WebGL: INVALID_/.test(msg.text()))
        errors.push(msg.text());
    });
    const results = [];
    const url = await server.url + '?touch=1&debug=1';
    const menu = async () => {
      await page.waitForFunction(() => running && scene === 0 && !saves.pending);
      await page.waitForTimeout(420);
    };
    await page.goto(url);
    await menu();
    for (const target of [60,30]) {
      const rows = await page.evaluate(sample, [30,48,60,75,80,90,120,144,165,240]);
      results.push({target,rows});
      console.log(name, target, rows.map(r => r.hz+'Hz='+r.fps).join(' '));
      assert.deepEqual(errors, []);
      for (const row of rows) {
        const label = target+' FPS at '+row.hz+' Hz';
        assert.equal(row.first, 0, 'late after pause: '+label);
        assert.equal(row.fps, Math.min(row.hz, target), 'rate drift: '+label);
        assert.ok(row.minGap >= Math.floor(row.hz/target) && row.maxGap <= Math.ceil(row.hz/target),
          'uneven pacing: '+JSON.stringify(row));
      }
      if (target === 60) {
        await save30fps(page);
        await page.reload();
        await menu();
      }
    }
    fs.writeFileSync(path.join(out, 'simulated.json'), JSON.stringify(results, null, 2)+'\n');
    console.log(name, 'PASS simulated refresh, redraw cadence and resume after pause');
  } finally {
    await browser?.close();
    await server.close();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
