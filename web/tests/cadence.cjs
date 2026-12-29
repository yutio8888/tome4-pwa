'use strict';
const assert = require('node:assert/strict');

// A Firefox preference is only a request. Check the observed callback
// rate separately, without inferring it from presentations or vice versa.
function requestedRate() {
  const flags = process.argv.slice(2).filter(arg => /^--raf(=|$)/.test(arg));
  if (!flags.length) return;
  const hz = Number(flags[0].slice(6));
  assert.ok(flags.length === 1 && Number.isInteger(hz) && hz >= 30 && hz <= 240,
    'Use one --raf=Hz argument with an integer from 30 to 240.');
  return hz;
}

function verifyRate(hz, measured) {
  if (hz) assert.ok(Math.abs(measured - hz) <= hz * 0.1,
    'Requested ' + hz + ' Hz but observed ' + measured + ' Hz at rest.');
}

async function measureRate(page, rate) {
  const idleHz = await page.evaluate(() => new Promise(resolve => {
    let first, n = 0;
    function measure(t) {
      first ??= t;
      if (t - first >= 1000) return resolve(+(1000*n/(t-first)).toFixed(2));
      n++;
      requestAnimationFrame(measure);
    }
    requestAnimationFrame(measure);
  }));
  verifyRate(rate, idleHz);
  return idleHz;
}

// Install via page.evaluate. Use performance.now() for scenario boundaries
// so events can be matched even if delivery is delayed by a busy frame.
// null distinguishes unavailable data (e.g. Firefox) from a clean run.
function observeTasks() {
  window.finishTasks = () => null;
  if (!globalThis.PerformanceObserver?.supportedEntryTypes?.includes('longtask')) return;
  const tasks = [];
  const collect = entries => {
    for (const e of entries) tasks.push({at:e.startTime, ms:e.duration});
  };
  const observer = new PerformanceObserver(list => collect(list.getEntries()));
  observer.observe({type:'longtask'});
  window.finishTasks = () => {
    collect(observer.takeRecords());
    observer.disconnect();
    return tasks;
  };
}

function overlappingTasks(tasks, start, end) {
  return tasks?.filter(t => t.at < end && t.at + t.ms > start) ?? null;
}

// Use the normal settings load after restarting a disposable profile.
async function save30fps(page) {
  await page.evaluate(() => {
    Module.FS.writeFile('/user/.t-engine/4.0/settings/display_fps.cfg','display_fps = 30\n');
    saves.flush();
  });
  await page.waitForFunction(() => !saves.pending || saves.failure, null, {polling:40,timeout:10000});
  assert.ok(await page.evaluate(() => !saves.failure), 'Failed to persist FPS setting');
}

module.exports = {requestedRate, verifyRate, measureRate, observeTasks, overlappingTasks, save30fps};
