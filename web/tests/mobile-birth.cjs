'use strict';

// The first campaign screen is already open. Use the 884 x 430 touch
// layout so the character is born with the currently mounted test add-ons.
module.exports = async function createBerserker({page, tap, log, name}) {
  for (const [x,y] of [[810,384],[79,97],[318,95],[79,169],[318,132],[817,389],[181,84]]) {
    await tap(x,y);
  }
  await page.waitForFunction(() => document.activeElement.id === 'ime');
  await page.keyboard.insertText(name);
  await page.waitForTimeout(350);
  await tap(840,44);
  await tap(796,382);
  await log(/LEVEL_FIRST_FRAME zone=trollmire/);
  await page.waitForTimeout(690);
  // Allocate a point, apply and close the introduction.
  for (const [x,y] of [[61,75],[116,387],[808,387],[697,345]]) await tap(x,y);
  await page.waitForFunction(() => scene === 2);
};
