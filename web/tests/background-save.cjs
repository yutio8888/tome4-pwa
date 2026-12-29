'use strict';

// Use the same Ctrl+S path as the toolbar and wait just long enough for
// the game to yield. The caller must send the next input exactly once.
async function beginSave(page) {
  const ticket = await page.evaluateHandle(() => {
    const state = {previous:Number(saves.lastSave), start:performance.now()};
    if (saves.pending || automatic.busy || !Module._te4_browser_save()) throw Error('Save rejected');
    // The backup can finish well before the last step of a long walk.
    // Observe both milestones independently on the same browser clock.
    function observe() {
      if (saves.failure || automatic.error) state.failed = true;
      else if (Number(saves.lastSave) !== state.previous && !saves.pending && !automatic.busy)
        state.end = performance.now();
      else requestAnimationFrame(observe);
    }
    requestAnimationFrame(observe);
    return state;
  });
  await page.waitForFunction(t => saves.saving || t.failed || t.end !== undefined, ticket);
  return ticket;
}

async function finishSave(page, ticket) {
  try {
    await page.waitForFunction(t => t.failed || t.end !== undefined, ticket);
    return await ticket.evaluate(async ({previous, start, end, failed}) => {
      if (failed || saves.failure || automatic.error) throw Error('Save or backup failed');
      const history = await copies.list();
      const time = Number(saves.lastSave);
      if (time <= previous || history[0]?.saved !== time || history.length > 2) throw Error('Backup is stale');
      return {previous, time, copies:history.length, start, end, elapsedMs:+(end - start).toFixed(2)};
    });
  } finally {
    await ticket.dispose();
  }
}

module.exports = {beginSave, finishSave};
