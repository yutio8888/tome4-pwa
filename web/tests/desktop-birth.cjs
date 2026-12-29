'use strict';

// Desktop campaign at the 1280 x 800 game canvas, after opening New Game.
module.exports = async function createBerserker({page, log, name}) {
  const click = async (x, y) => {
    const box = await page.locator('#canvas').boundingBox();
    await page.mouse.click(box.x + x * box.width / 1280, box.y + y * box.height / 800);
    await page.waitForTimeout(180);
  };
  for (const [x,y] of [[175,232],[455,232],[176,282],[470,257],[239,145]]) await click(x,y);
  await page.waitForFunction(() => document.activeElement.id === 'ime');
  await page.keyboard.insertText(name);
  await page.waitForTimeout(250);
  await click(178,674);
  await log(/LEVEL_FIRST_FRAME zone=trollmire/);
  await page.waitForTimeout(500);
  await page.keyboard.press('Escape');
  await page.waitForTimeout(560);
  await page.keyboard.press('Enter');
  await page.waitForFunction(() => scene === 2);
  await page.waitForTimeout(500);
};
