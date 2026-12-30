'use strict';
const {clickTool} = require('./driver.cjs');

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {addon, graphics, zip} = require('./addon-fixtures.cjs');
const birth = require('./desktop-birth.cjs');

// Generate a solid tile inside transparent atlas gutters and a red inner
// edge on both hotbar strips. No game graphics are needed for this test.
async function fixtures(page, deflate) {
  const images = await page.evaluate(() => {
    const png = (side, color, x, y, w, h) => {
      const c = document.createElement('canvas');
      c.width = c.height = side;
      const ctx = c.getContext('2d');
      ctx.fillStyle = color;
      ctx.fillRect(x, y, w, h);
      return c.toDataURL().split(',')[1];
    };
    return [png(256, '#38ba72', 68, 68, 64, 64),
      png(64, '#ff0000', 0, 60, 64, 4), png(64, '#ff0000', 0, 0, 64, 4)];
  });
  const [atlas, top, bottom] = images.map(data => Buffer.from(data, 'base64'));
  const dir = 'data/gfx/dark-ui/minimalist/hotkeys/';
  const gfx = {...graphics(),
    'data/gfx/ts-gfx-terrain1.png':atlas,
    'data/gfx/ts-gfx-terrain.lua':[
      '_G.__width, _G.__height = 256, 256',
      '_G["/data/gfx/shockbolt/terrain/qa.png"] = {set="/data/gfx/ts-gfx-terrain1.png",',
      'x=68/256, y=68/256, w=64, h=64, factorx=0.25, factory=0.25}'
    ].join('\n'),
    [dir+'hotkey_8.png']:top, [dir+'hotkey_2.png']:bottom};
  const hook = addon('seams');
  hook['hooks/load.lua'] = fs.readFileSync(path.join(__dirname, 'seams.lua'), 'utf8');
  const file = (name, files) => ({name, mimeType:'application/octet-stream', buffer:zip(files, {stored:!deflate})});
  return [file('tome-gfx.team', gfx), file('tome-seams.teaa', hook)];
}

function measure() {
  const copy = document.createElement('canvas');
  copy.width = canvas.width;
  copy.height = canvas.height;
  const ctx = copy.getContext('2d');
  ctx.drawImage(canvas, 0, 0);
  const scale = canvas.width / 1280;
  // Lighting varies gradually across the floor. Check adjacent pixels on
  // both axes, including the corners, instead of requiring flat lighting.
  const sample = (x, y, width, height, channel) => {
    const region = ctx.getImageData(x*scale, y*scale, width*scale, height*scale);
    const rgba = region.data, stride = region.width * 4;
    let min = 255, max = 0, jump = 0;
    for (let i = channel; i < rgba.length; i += 4) {
      min = Math.min(min, rgba[i]);
      max = Math.max(max, rgba[i]);
      if (i % stride >= 4) jump = Math.max(jump, Math.abs(rgba[i] - rgba[i-4]));
      if (i >= stride) jump = Math.max(jump, Math.abs(rgba[i] - rgba[i-stride]));
    }
    return {min, max, jump};
  };
  return {
    field:sample(344, 246, 176, 200, 1),
    // Stay between map boundaries. The red strip must leave the green
    // channel intact at the far end, and keep its own red inner edge.
    above:sample(792, 470, 24, 4, 1), below:sample(792, 654, 24, 4, 1),
    top:sample(792, 533, 24, 2, 0), bottom:sample(792, 593, 24, 2, 0)
  };
}

module.exports = async function testSeams({page, log, snap, wait, click, select, apply, restart, deflate}) {
  await select(...await fixtures(page, deflate));
  await apply();
  await restart();
  const key = name => page.keyboard.press(name);
  await key('Enter');
  await log(/done loading module.*Age of Ascendancy/);
  await wait(720);
  await birth({page,log,name:'Edges'});
  const failures = [];
  for (const [i,ui] of [100,100,100,125,150].entries()) {
    if (ui !== 100) {
      await page.setViewportSize({width:1280*ui/100, height:800*ui/100});
      await page.waitForFunction(n => canvas.width === 1280*n/100, ui);
      await clickTool(page, 'display-button');
      await click('input[name="zoom"][value="'+ui+'"]');
      await wait(420);
      await key('Escape');
    }
    await page.mouse.move(12,8);
    await key('Numpad5');
    const mark = await log(new RegExp('QA gfx seams\\t'+(i+1)+'\\t'));
    await wait(330);
    await snap('step-'+(i+1));
    const stats = await page.evaluate(measure);
    console.log(mark, ui, JSON.stringify(stats));
    const {field,above,below,top,bottom} = stats;
    if (field.min < 130 || field.jump > 4) failures.push('terrain '+(i+1));
    if (above.min < 120 || below.min < 120 || above.jump > 4 || below.jump > 4 ||
        top.min < 240 || bottom.min < 240)
      failures.push('hotbar '+(i+1));
  }
  assert.deepEqual(failures, []);
  console.log('PASS atlas edges and both hotbar strips at five scales');
};
