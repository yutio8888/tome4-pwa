'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {measureRate, observeTasks, overlappingTasks} = require('./cadence.cjs');
const {beginSave, finishSave} = require('./background-save.cjs');

module.exports = async function turns({page, log, snap, out, fps, rate, soak}) {
  const waitTurn = () => page.touchscreen.tap(81,357);
  await waitTurn();
  const crowd = await log(/QA hook crowd/);
  console.log(await log(/QA hook setup lore PASS/));
  assert.match(crowd, /QA hook crowd\s+12\s+50\s+high-peak\s+\d+$/);
  assert.equal(Number(crowd.split(/\s+/).at(-1)), fps, 'unexpected display_fps');
  await page.waitForFunction(() => scene === 2 && !saves.pending && !automatic.busy);
  await snap('crowd');
  const idleHz = await measureRate(page, rate);
  await page.evaluate(observeTasks);
  await page.evaluate(() => {
    // Timestamp budget claims at the browser boundary. All callbacks in
    // one animation frame have the same document timeline timestamp.
    const claims = [], frames = [], releases = [], readyFrames = [];
    // Start when the browser delivers the input. A synthetic event's
    // timeStamp also includes the automation driver's dispatch delay.
    addEventListener('touchend', () => releases.push(performance.now()), true);
    const original = console.log;
    console.log = function(line, ...rest) {
      if (typeof line === 'string' && line.startsWith('QA budget')) {
        const [action, requested, left] = line.split('\t').slice(1).map(Number);
        claims.push({at:document.timeline.currentTime, action, requested, left});
        return;
      }
      // Game.display confirms control before the backend presents this
      // frame. Use the next actual blit, including the last partial frame.
      if (typeof line === 'string' && line.startsWith('QA hook action\t')) readyFrames.push(frames.length);
      return original.call(this, line, ...rest);
    };
    const proto = WebGL2RenderingContext.prototype;
    const blit = proto.blitFramebuffer;
    proto.blitFramebuffer = function(...args) {
      const result = Reflect.apply(blit, this, args);
      if (args[5] > args[7]) frames.push(performance.now());
      return result;
    };
    window.probe = {claims, frames, releases, readyFrames, version:document.documentElement.dataset.revision};
  });
  const count = soak ? 120 : 20;
  const turns = [], writes = [];
  for (let n = 1; n <= count; n++) {
    const event = new RegExp('QA hook action\\s+' + n + '\\s');
    // Exercise a real input while a background save is yielding. Do not
    // retry the tap. After the turn, check both the commit and the backup.
    const overlap = soak && n % 30 === 15;
    const ticket = overlap && await beginSave(page);
    await waitTurn();
    const [,id,ticks,npc,elapsed,heapKiB,saving] = (await log(event)).split('\t');
    turns.push({id:+id, ticks:+ticks, npc:+npc, elapsed:+elapsed, heapKiB:+heapKiB, saving:saving === '1'});
    if (ticket) writes.push({turn:n, ...await finishSave(page, ticket)});
  }
  // Firefox can report presentation gaps without the Long Tasks API.
  const sample = await page.evaluate(() => ({
    ...window.probe, longTasks:window.finishTasks()
  }));
  const {claims, frames, releases, readyFrames, longTasks} = sample;
  assert.ok(frames.length >= turns.length, 'missing presentations during combat');
  assert.equal(releases.length, turns.length, 'missing touch release during combat');
  assert.equal(readyFrames.length, turns.length, 'missing player-ready frame');
  turns.forEach((turn,i) => {
    const presented = frames[readyFrames[i]];
    assert.ok(presented >= releases[i] && (!i || releases[i] >= frames[readyFrames[i-1]]),
      'wait did not finish on a separate presentation');
    turn.touchToPresentMs = +(presented - releases[i]).toFixed(2);
  });
  for (const write of writes) {
    const i = write.turn - 1;
    assert.ok(write.start <= releases[i], 'wait preceded save request');
    write.toPresentMs = +(frames[readyFrames[i]] - write.start).toFixed(2);
    write.longTasks = overlappingTasks(longTasks, write.start, write.end);
  }
  const percentile95 = values => [...values].sort((a,b) => a-b)[Math.ceil(values.length*.95)-1];
  const gaps = frames.slice(1).map((v,i) => v-frames[i]);
  const summary = {
    fps:+(1000 * (frames.length - 1)/(frames.at(-1) - frames[0])).toFixed(2),
    frameP95Ms:+percentile95(gaps).toFixed(1),
    maxFrameGapMs:+Math.max(...gaps).toFixed(1),
    longTasks:longTasks?.length ?? null,
    longTaskMs:longTasks?.reduce((sum,t) => sum+t.ms,0) ?? null,
    maxReadyMs:Math.max(...turns.map(t => t.elapsed)),
    readyP95Ms:percentile95(turns.map(t => t.elapsed)),
    touchToPresentP95Ms:percentile95(turns.map(t => t.touchToPresentMs)),
    gapsOver50Ms:gaps.filter(ms => ms > 50).length,
    peakHeapKiB:Math.max(...turns.map(t => t.heapKiB)),
    waitsWhileSaving:turns.filter(t => t.saving).length,
    npcActions:turns.reduce((s,t) => s+t.npc,0),
    claims:claims.length,
    sameFrame:claims.filter((c,i) => i && c.at === claims[i-1].at).length,
    renewed:claims.filter((c,i) => i && c.action === claims[i-1].action &&
      c.at !== claims[i-1].at && c.left > claims[i-1].left).length
  };
  fs.writeFileSync(path.join(out,'turns.json'), JSON.stringify({
    summary, ...sample, targetFps:fps, requestedHz:rate, idleHz, turns, writes
  }, null, 2)+'\n');
  await snap('after');
  assert.equal(await page.evaluate(() => scene), 2);
  assert.deepEqual(turns.map(t => t.id), Array.from({length:count}, (_, i) => i+1));
  assert.ok(turns.every(t => t.ticks > 0 && t.elapsed >= 0 && t.heapKiB > 0));
  assert.ok(turns.some(t => t.npc > 0));
  if (soak) {
    assert.equal(writes.length, 4);
    assert.equal(writes.at(-1).copies, 2);
    assert.ok(writes.some(w => turns[w.turn-1].saving), 'no input overlapped a save');
  }
  // Even a command delivered while the writer is suspended should
  // negotiate a shared budget instead of falling back to one tick per frame.
  assert.deepEqual([...new Set(claims.map(c => c.action))], turns.map(t => t.id));
  for (let i = 0; i < claims.length; ++i) {
    const c = claims[i];
    assert.ok(fps === 30 ? c.requested === 10 : c.requested >= 6 && c.requested <= 9);
    assert.ok(Number.isFinite(c.at) && c.left >= 0 && c.left <= c.requested);
    if (i && c.at === claims[i-1].at) {
      assert.ok(c.left <= claims[i-1].left, 'renewed budget within one animation frame');
    }
  }
  assert.ok(summary.sameFrame > 0, 'no consecutive ticks shared a frame');
  console.log('PASS High Peak, ' + count + ' waits, 12 enemies', idleHz + ' Hz, target ' + fps, JSON.stringify(summary));
};
