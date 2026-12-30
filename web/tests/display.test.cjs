'use strict';

const assert = require('node:assert/strict');
const test = require('node:test');
const {desktopSize, shaderOptions} = require('../display.js');

test('shader presets default to light and validate independent fog and gamma settings', () => {
  for (const saved of [undefined, null, false, 'high', {}, {quality:3, weather:-1, gamma:101.5}])
    assert.deepEqual(shaderOptions(saved), {quality:1, weather:1, gamma:100});
  for (const quality of [0,1,2]) {
    assert.deepEqual(shaderOptions({quality}), {quality, weather:quality, gamma:100});
    for (const weather of [0,1,2]) for (const gamma of [60,95,100,101,180]) {
      const saved = {quality,weather,gamma};
      assert.deepEqual(shaderOptions(saved), saved);
    }
  }
  assert.equal(shaderOptions({gamma:'125'}).gamma, 100);
  assert.equal(shaderOptions({gamma:185}).gamma, 100);
});

test('native mode maps the desktop to physical pixels and keeps logical UI size', () => {
  for (const [w,h,dpr] of [[1280,800,1],[1920,1080,1],[1366,768,1.25],[1600,900,1.5],
    [1280,800,2],[1920,1080,2],[3440,1440,1],[5120,1440,1]]) {
    const size = desktopSize(w,h,dpr,100,100);
    assert.deepEqual(size,{width:Math.round(w*dpr),height:Math.round(h*dpr),scale:dpr,zoom:dpr,capped:false});
  }
});

test('enlarging the UI preserves resolution and reducing quality reduces the pixel count', () => {
  const render = (quality, ui) => {
    const {width,height,zoom} = desktopSize(1920,1080,2,quality,ui);
    return [width,height,zoom];
  };
  assert.deepEqual(render(100,125),[3840,2160,2.5]);
  assert.deepEqual(render(100,200),[3840,2160,2.75]);
  assert.deepEqual(render(80,125),[3072,1728,2]);
  assert.deepEqual(render(65,100),[2496,1404,1.3]);
  assert.equal(desktopSize(1280,800,1,100,150).zoom,1.25);
});

test('small windows, extreme aspect ratios and limited hardware still fit', () => {
  const small = desktopSize(990,656,1,100,100);
  assert.equal(small.width,1024);
  assert.equal(small.height,679);
  assert.equal(small.zoom,1);
  const capped = desktopSize(2560,1440,2,100,100);
  assert.deepEqual(capped,{width:3840,height:2160,zoom:1.5,scale:1.5,capped:true});
  assert.equal(desktopSize(4000,500,2,100,100,2048).width,2048);
  assert.equal(desktopSize(250,4000,2,100,100,2048).height,2048);
});

test('rounding never exceeds the WebAssembly or hardware limits', () => {
  // Sweep portrait, ultrawide, fractional scaling and both sides of the
  // pixel budget, including values right on the rounding boundary.
  for (const limit of [2048,4096,5120]) {
    for (let i = 1; i <= 20000; ++i) {
      const w = 1 + (i * 53 % 31001) / 4;
      const h = 1 + (i * 97 % 20101) / 4;
      const size = desktopSize(w,h,(2 + i % 15) / 4,[100,80,65][i%3],100 + (i%5)*25,limit);
      const {width,height,zoom} = size;
      assert.ok(Number.isInteger(width) && Number.isInteger(height));
      assert.ok(width <= limit && height <= limit && width*height <= 3840*2160);
      assert.ok(zoom >= 1 && zoom <= 2.75);
      assert.ok(width / zoom >= 1024 - 1e-9 && height / zoom >= 640 - 1e-9);
      if (w/h >= 1024/limit && w/h <= limit/640) {
        assert.ok(Math.abs(w*height - h*width) <= w + h);
      }
    }
  }
});
