'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {measureRate, observeTasks, overlappingTasks} = require('./cadence.cjs');
const {beginSave, finishSave} = require('./background-save.cjs');

module.exports = async function travel({page, log, snap, out, fps, rate, keyboard, soak}) {
  const tap = () => page.touchscreen.tap(81,357);
  if (keyboard) await page.keyboard.press('Numpad5');
  else await tap();
  const ready = (await log(/QA pace ready/)).split('\t').slice(1).map(Number);
  const [w,h,x,y,target,frontiers,terrainMs] = ready;
  assert.deepEqual([w,h,x,y,target], [65,40,2,20,fps]);
  assert.equal(frontiers, 100, 'reachable directions at edges and corners');
  assert.ok(terrainMs >= 0, 'terrain update checks did not run');
  await page.waitForFunction(() => scene === 2 && !saves.pending && !automatic.busy);
  await snap('ready');
  const idleHz = await measureRate(page, rate);
  await page.evaluate(observeTasks);
  await page.evaluate(() => {
    window.paceFrame = 0;
    const count = () => { window.paceFrame++; requestAnimationFrame(count); };
    requestAnimationFrame(count);
    const original = console.log;
    window.pace = [];
    const recordStop = () => {
      const first = pace[0];
      if (first?.args[0] === 'interrupt' || first?.args[0] === 'cancel') {
        first.interrupt = {at:performance.now(), steps:pace.length - 1};
      }
    };
    addEventListener('touchend', recordStop, true);
    addEventListener('keydown', event => { if (event.key === 'Escape') recordStop(); }, true);
    console.log = function(line, ...rest) {
      if (typeof line === 'string' && line.startsWith('QA pace ')) {
        const [label,...args] = line.split('\t');
        pace.push({frame:window.paceFrame, time:performance.now(), label, args});
        if (label === 'QA pace step') return;
      }
      return original.call(this, line, ...rest);
    };
  });

  const results = {};
  for (const name of ['rest','before','explore','interrupt','cancel','danger-rest','danger-move','town-rest','town-explore']) {
    const town = name.startsWith('town-');
    if (name === 'town-rest') {
      if (keyboard) await page.keyboard.press('Numpad5');
      else await tap();
      await log(/QA hook town\s+town-derth/);
      await page.waitForFunction(() => scene === 2 && !saves.pending && !automatic.busy);
    }
    const ticket = soak && town && await beginSave(page);
    if (keyboard) await page.keyboard.press(['rest','interrupt','danger-rest','town-rest'].includes(name) ? 'r' : 'z');
    else await tap();
    if (name === 'interrupt' || name === 'cancel') {
      // Count from the actual command, before polling the node-side log.
      // A 50-cell corridor can already be complete after 200 ms at 240 Hz.
      await page.waitForFunction(label => pace[0]?.args[0] === label &&
        window.paceFrame >= pace[0].frame + 5, name);
      if (keyboard) await page.keyboard.press('Escape');
      else await page.touchscreen.tap(486,224);
    }
    await log(new RegExp('QA pace begin\\s+' + name));
    const line = await log(new RegExp('QA pace end\\s+' + name));
    const [elapsed, ticks, rests, steps, endX, endY, npcActions] = line.split('\t').slice(2).map(Number);
    const entries = await page.evaluate(() => pace.splice(0));
    assert.equal(entries[0].label, 'QA pace begin');
    assert.equal(entries.at(-1).label, 'QA pace end');
    const frames = entries.at(-1).frame - entries[0].frame;
    const pathSteps = entries.slice(1,-1);
    const [startX,startY,saving] = entries[0].args.slice(1).map(Number);
    results[name] = {elapsed, ticks, rests, steps, startX, startY, endX, endY, frames, npcActions, pathSteps,
      start:entries[0].time, end:entries.at(-1).time};
    if (pathSteps.length > 1) {
      const gaps = pathSteps.slice(1).map((step,i) => step.time - pathSteps[i].time);
      results[name].maxStepGapMs = +Math.max(...gaps).toFixed(2);
    }
    if (ticket) {
      assert.equal(saving, 1, 'command did not overlap a save');
      const write = results[name].write = await finishSave(page, ticket);
      assert.ok(write.start <= results[name].start && results[name].start <= write.end);
      write.toActionEndMs = +(results[name].end - write.start).toFixed(2);
      if (steps) write.toFirstStepMs = +(pathSteps[0].time - write.start).toFixed(2);
    }
    if (name === 'interrupt' || name === 'cancel') {
      const stop = entries[0].interrupt;
      assert.ok(stop && stop.at <= entries.at(-1).time, 'did not receive cancellation');
      assert.equal(steps, stop.steps, 'moved again after receiving cancellation');
      results[name].stopMs = +(entries.at(-1).time - stop.at).toFixed(2);
    }
    assert.equal(pathSteps.length, steps);
    let px = startX, py = startY;
    for (const [index,entry] of pathSteps.entries()) {
      assert.equal(entry.label, 'QA pace step');
      const [i,nx,ny] = entry.args.map(Number);
      assert.equal(i,index+1);
      assert.equal(Math.max(Math.abs(px-nx),Math.abs(py-ny)),1,'skipped a tile');
      if (!town) assert.deepEqual([nx,ny], [x+index+1,y]);
      px = nx;
      py = ny;
      // The command itself makes the first move before the ordinary tick.
      if (index > 1) assert.ok(entry.frame > pathSteps[index-1].frame, 'ran past a move');
    }
    assert.deepEqual([endX,endY], [px,py]);
    if (town) assert.ok(npcActions >= 5 * (rests + steps), 'town NPCs did not act');
    else assert.deepEqual([startX,startY], [x,y]);
    if (name !== 'town-explore') assert.equal(ticks, 10 * (rests + steps), 'turn skipped or duplicated');
    if (name === 'town-explore') {
      assert.deepEqual([rests,endX,endY], [0,0,20]);
      assert.ok(steps >= 19 && Math.abs(ticks - 10 * steps) <= 1, line);
      assert.ok(frames <= steps * 3, 'town exploration stalled between steps');
    } else if (name === 'rest' || name === 'before' || name === 'town-rest') {
      assert.deepEqual([rests, steps], [40,0]);
      assert.ok(frames >= 16 && frames <= 100, 'expected fast, bounded rest batches');
    } else if (name === 'explore') {
      assert.deepEqual([rests, steps], [0,50]);
      assert.ok(frames <= 125, 'exploration stalled between steps');
    } else if (name === 'interrupt') {
      assert.ok(rests > 0 && rests < 500 && steps === 0, 'rest did not stop on input');
    } else if (name === 'danger-rest') {
      assert.deepEqual([rests, steps, ticks], [4,0,40], 'rest continued with a visible hostile');
    } else if (name === 'danger-move') {
      assert.deepEqual([rests, steps, ticks], [0,4,40], 'exploration continued with a visible hostile');
    } else {
      assert.ok(steps > 0 && steps < 50 && rests === 0, 'exploration did not stop on input');
    }
    await page.waitForTimeout(160);
  }
  const tasks = await page.evaluate(() => window.finishTasks());
  for (const r of Object.values(results)) {
    r.longTasks = overlappingTasks(tasks, r.start, r.end);
    if (r.write) r.write.longTasks = overlappingTasks(tasks, r.write.start, r.write.end);
  }
  const revision = await page.evaluate(() => document.documentElement.dataset.revision);
  const display = await page.evaluate(() => ({width:canvas.width, height:canvas.height, dpr:devicePixelRatio}));
  fs.writeFileSync(path.join(out,'travel.json'),
    JSON.stringify({revision, keyboard, display, fps, requestedHz:rate, idleHz, terrainMs, frontiers, results}, null, 2)+'\n');
  await snap('after');
  console.log('PASS travel, ordered frontiers, interruption, frames and elapsed ms', idleHz + ' Hz',
    Object.entries(results).map(([name,r]) => [name,r.frames,r.elapsed]));
};
