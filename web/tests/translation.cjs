'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {zip, addon} = require('./addon-fixtures.cjs');

module.exports = async function translation({page, desktop, prompts, log, wait, snap, tap,
  tool, stored, select, finish, apply, restart}) {
  const mounts = () => page.evaluate(() =>
    Module.FS.readdir('/game/addons').filter(name => name.startsWith('tome-chn-mod')));
  const state = () => page.locator('#translation-state').textContent();
  const manager = () => tool('#addons');
  const install = async (id, files) => {
    await select({name:id + '.teaa', mimeType:'application/octet-stream', buffer:zip(files)});
    await apply();
  };
  assert.deepEqual(await stored(), []);
  assert.deepEqual(await mounts(), ['tome-chn-mod']);
  assert.match(await state(), /v0\.3\.24.*已启用/);
  await snap('built-in');
  await finish('#translation-toggle');
  await restart();
  assert.deepEqual(await mounts(), []);
  await manager();
  assert.match(await state(), /已停用/);
  await finish('#translation-toggle');
  await install('local', addon('chn-mod'));
  await restart();
  assert.deepEqual(await mounts(), ['tome-chn-mod.teaa']);
  await manager();
  assert.match(await state(), /本地/);
  assert.ok(await page.locator('#translation-toggle').isHidden());
  await snap('override');
  await finish('[aria-label="停用 Test chn-mod"]');
  await restart();
  assert.deepEqual(await mounts(), []);
  await manager();
  prompts.push({pattern:/移除/, ok:true});
  await finish('[aria-label="移除 Test chn-mod"]');
  assert.ok(await page.locator('#addon-restart').isVisible());
  console.log('PASS built-in preference, local override and disabled local copy');

  const probe = addon('translationcheck');
  probe['hooks/load.lua'] = fs.readFileSync(path.join(__dirname, 'translation.lua'), 'utf8');
  await install('probe', probe);
  await restart();
  assert.deepEqual(await mounts(), ['tome-chn-mod']);
  if (desktop) await page.keyboard.press('Enter');
  else await tap(402,116);
  await log(/QA hook chn supplement loaded/);
  await log(/done loading module.*Age of Ascendancy/);
  await wait(850);
  assert.deepEqual(await page.evaluate(() => [...addons.loaded.get('tome')].sort()),
    ['chn-mod', 'translationcheck']);
  const birth = require(desktop ? './desktop-birth.cjs' : './mobile-birth.cjs');
  await birth({page, tap, log, name:'译文'});
  if (desktop) await page.keyboard.press('Numpad5');
  else await tap(81,357);
  for (const i of [1,2]) {
    const line = await log(new RegExp('QA hook chn prompt\\s+' + i));
    await wait(470);
    await snap('popup-' + i);
    if (desktop) {
      if (i === 1) await page.keyboard.press('ArrowDown');
      await page.keyboard.press(i === 1 ? 'Enter' : 'Escape');
    } else {
      const [x,y] = line.split(/\s+/).slice(-2).map(Number);
      const box = await page.locator('#canvas').boundingBox();
      await tap(Math.floor(box.x + box.width*x), Math.floor(box.y + box.height*y));
    }
  }
  await log(/QA hook chn popup passed/);
  await log(/QA hook chn tabs passed/);
  await wait(500);
  await snap('web-tab');
  await manager();
  assert.match(await state(), /已加载/);
  assert.ok(await page.locator('#translation-toggle').isDisabled());
  await snap('loaded');
  console.log('PASS actual supplemental text, B165 selection, cancellation, translated options and Web tab');
};
