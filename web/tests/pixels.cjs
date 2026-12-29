#!/usr/bin/env node
'use strict';
const assert = require('node:assert/strict');
const {serve, launch} = require('./driver.cjs');
const name = process.argv[2] || 'chromium';

// Observe only the small-texture fixture. On the second run report an OOM
// after a group has been created, while the first size still has spares.
function observeAllocations() {
  const proto = WebGL2RenderingContext.prototype;
  const {createTexture, deleteTexture, texStorage2D, getError} = proto;
  const live = new Set(), log = console.log;
  let active = false, inject = location.search === '?oom';
  const stats = window.allocations = {sizes:{}, injected:false, live:0};
  console.log = function(line, ...rest) {
    if (line === 'renderer WebGL2 small textures: begin') active = true;
    if (line === 'renderer WebGL2 small textures: ok') active = false;
    return log.call(this, line, ...rest);
  };
  proto.createTexture = function() {
    const texture = createTexture.call(this);
    if (active) live.add(texture);
    stats.live = live.size;
    return texture;
  };
  proto.deleteTexture = function(texture) {
    live.delete(texture);
    stats.live = live.size;
    return deleteTexture.call(this, texture);
  };
  proto.texStorage2D = function(target, levels, format, w, h) {
    const key = w + 'x' + h;
    if (active) stats.sizes[key] = (stats.sizes[key] || 0) + 1;
    return texStorage2D.apply(this, arguments);
  };
  proto.getError = function() {
    const code = getError.call(this);
    if (code === this.NO_ERROR && active && inject && stats.sizes['128x64'] === 4) {
      stats.injected = true;
      inject = false;
      return this.OUT_OF_MEMORY;
    }
    return code;
  };
}

async function run() {
  const server = serve('build/web/pixels');
  let browser;
  try {
    const url = await server.url;
    browser = await launch(name);
    const page = await browser.newPage();
    const errors = [];
    page.on('console', msg => {
      const line = msg.text();
      console.log(line);
      if (line.includes('TEST FAIL') || line.includes('INVALID_')) errors.push(line);
    });
    page.on('pageerror', error => errors.push(error.message));
    await page.addInitScript(observeAllocations);
    for (const inject of [false,true]) {
      await page.goto(url + (inject ? '?oom' : ''));
      await page.waitForFunction(() => /^(Exit |Failed: )/.test(document.title), null, {timeout:15000});
      assert.deepEqual(errors, []);
      assert.equal(await page.title(), 'Exit 0');
      const red = [255,0,0,255], blue = [0,0,255,255];
      assert.deepEqual(await page.evaluate(() => Module.offscreen), [red,blue], 'presented canvas orientation');
      assert.deepEqual(await page.evaluate(() => Module.presented), [red,red], 'non-present frame changed the canvas');
      assert.deepEqual(await page.evaluate(() => window.allocations), {
        sizes:{'256x32':16,'128x64':inject ? 9 : 8,'63x64':1}, injected:inject, live:0
      });
    }
    console.log(name, 'PASS • WebGL 2 canvas, texture batches, OOM retry and teardown');
  } finally {
    if (browser) await browser.close();
    server.close();
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
