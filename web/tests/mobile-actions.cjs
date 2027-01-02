'use strict';
const assert = require('node:assert/strict');

module.exports = async function mobileActions({page, tap, log, lines, snap, tool}) {
  const targeting = async () => {
    await page.waitForFunction(() => scene === 1);
    assert.ok(await page.locator('#save').isDisabled());
  };
  const onMap = () => page.waitForFunction(() => scene === 2 && !document.getElementById('save').disabled);
  const count = pattern => lines.filter(line => pattern.test(line)).length;
  const auto = () => tap(845,393);
  const cast = /QA hook confirmed\s+T_STUNNING_BLOW_ASSAULT/;
  const aim = /QA hook own aim\s+T_STUNNING_BLOW_ASSAULT/;
  await tap(81,357);
  await log(/QA hook dummy ready/);
  await targeting();
  await tap(190,51); // Talents tab
  await snap('enemy-skills');
  await tap(65,120);
  await log(/QA hook public tooltip PASS/);
  await snap('enemy-detail');
  await tool('#back');
  await page.waitForTimeout(330);
  await tool('#back');
  await onMap();

  await tap(735,168); // normal hotkey, not an auto-fight request
  await targeting();
  await auto();
  assert.equal(await page.evaluate(() => scene), 1);
  assert.equal(count(aim), 0);
  await tap(724,30);
  await onMap();
  // Select the option and open its picker using actual touch events.
  // The final partial view ends at slot 84 in both layouts.
  for (const [preset, row, size, navY, cells] of [
    ['compact', 278, 30, 135, [[856,344], [724,180], [821,311]]],
    ['dense',   329, 36, 168, [[857,347], [721,211], [857,238]]],
  ]) {
    await tap(852,30);
    await tap(392,231);
    await tap(225,201);
    await tap(225,201);
    await tap(386,row);
    await tap(735,382);
    await onMap();
    await snap('grid-' + preset);
    for (const [index, cell] of cells.entries()) {
      if (index) await tap(844,navY);
      const expected = [size, size + 1, 84][index];
      const from = lines.length;
      await tap(...cell);
      await targeting();
      const hits = lines.slice(from).filter(line => line.includes('QA hook hotbar'));
      assert.deepEqual(hits.map(line => line.trim().split(/\s+/).slice(-3)),
        [[preset, String(size), String(expected)]]);
      await tap(724,30);
      await onMap();
    }
    await tap(736,navY);
    await tap(736,navY);
  }
  console.log('PASS 30/36-slot touch grids, boundary activation and last partial view');
  for (let i = 1; i <= 2; i++) {
    await auto();
    await targeting();
    assert.equal(count(aim), i);
    assert.equal(count(cast), 0);
    if (i === 1) {
      await snap('fight-aim');
      await tap(724,30);
      await onMap();
    }
  }
  await auto();
  await log(cast);
  await onMap();
  await snap('fight-confirm');
  await auto();
  await onMap();
  await tap(81,357);
  await log(/QA hook cooldown\s+[1-9]/);
  assert.equal(count(aim), 2);
  assert.equal(count(cast), 1);
  console.log('PASS public talent details, unrelated aim, cancel, second tap, single cast and cooldown');
};
