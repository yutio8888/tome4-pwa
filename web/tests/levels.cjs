'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {observeTasks, overlappingTasks} = require('./cadence.cjs');

module.exports = async function levels({page, log, snap, out, ready}) {
  const visits = [];
  for (let i = 1; i <= 9; i++) {
    await page.touchscreen.tap(81, 357);
    const line = await log(new RegExp('QA pace level\\s+' + i + '\\s'));
    const [, changeMs, readyMs, heapKiB] = line.split('\t').slice(1).map(Number);
    assert.ok(changeMs >= 0 && readyMs >= changeMs && heapKiB > 0, line);
    visits.push({changeMs, readyMs, heapKiB});
    await page.waitForFunction(() => scene === 2 && !saves.pending && !automatic.busy);
  }
  const [steps, maxStepMs, heapKiB] = (await log(/QA pace collected/)).split('\t').slice(1).map(Number);
  assert.ok(steps > 0 && maxStepMs >= 0 && heapKiB > 0);
  await snap('revisited');
  // Same entry point as the Web save button. Measure the worst gap seen
  // by an animation callback separately from the full commit and backup.
  await page.evaluate(observeTasks);
  const writes = await page.evaluate(async () => {
    const frame = () => new Promise(resolve => requestAnimationFrame(() => resolve(performance.now())));
    const samples = [];
    for (let i = 0; i < 3; i++) {
      const prev = saves.lastSave;
      const start = await frame();
      let last = start, frames = 0, maxGapMs = 0;
      if (!Module._te4_browser_save()) throw Error('Save request rejected');
      do {
        const now = await frame();
        frames++;
        maxGapMs = Math.max(maxGapMs, now - last);
        last = now;
        if (saves.failure || automatic.error || now - start > 30000) throw Error('Save or backup failed');
      } while (prev === saves.lastSave || saves.pending || automatic.busy);
      const history = await copies.list();
      if (history[0]?.saved !== Number(saves.lastSave)) throw Error('Missing latest backup');
      samples.push({start,frames, maxGapMs, totalMs:last-start, copies:history.length});
    }
    return samples;
  });
  const tasks = await page.evaluate(() => window.finishTasks());
  for (const w of writes) w.longTasks = overlappingTasks(tasks, w.start, w.start+w.totalMs);
  assert.ok(writes.every(w => w.frames > 1 && w.maxGapMs > 0 && w.copies <= 2));
  assert.equal(writes.at(-1).copies, 2);
  // Reload from IndexedDB so an in-memory object graph can't mask missing
  // save data. Check the saved preview through the browser's PNG decoder.
  await page.reload();
  await ready();
  const preview = await page.evaluate(async () => {
    const Original = window.Worker;
    let compressed = 0, terminated = 0, blocked = 0, archive;
    try {
      window.Worker = class extends Original {
        constructor(...args) {
          super(...args);
          this.addEventListener('message', e => { if (e.data instanceof Blob) compressed++; });
        }
        terminate() { terminated++; super.terminate(); }
      };
      archive = await Characters.pack(Module.FS);
      if (compressed !== 1 || terminated !== 1) throw Error('Backup worker failed to run or close');
      window.Worker = class {
        constructor() { blocked++; throw new DOMException('Worker disabled', 'SecurityError'); }
      };
      const fallback = await Characters.pack(Module.FS);
      const a = new Uint8Array(await archive.arrayBuffer()), b = new Uint8Array(await fallback.arrayBuffer());
      if (blocked !== 1 || a.length !== b.length || !a.every((v, i) => b[i] === v))
        throw Error('Worker and fallback backups differ');
    } finally {
      window.Worker = Original;
    }
    const entries = await Characters.unpack(archive);
    if (entries.size !== 1) throw Error('Expected one saved character');
    const png = entries.values().next().value.get('cur.png');
    if (!png?.length) throw Error('Missing save preview');
    const image = await createImageBitmap(new Blob([png], {type:'image/png'}));
    const dimensions = [image.width, image.height];
    image.close();
    return dimensions;
  });
  assert.ok(preview.every(size => size > 0));
  await page.touchscreen.tap(425, 94);
  await page.waitForFunction(() => scene === 2);
  await page.touchscreen.tap(81, 357);
  await log(/QA pace resumed\s+2/);
  await page.waitForFunction(() => scene === 2 && !saves.pending && !automatic.busy);
  const matchedPixels = await page.evaluate(async () => {
    const read = async name => {
      const file = '/user/.t-engine/4.0/tome/save/qa-' + name + '.png';
      const bytes = Module.FS.readFile(file);
      Module.FS.unlink(file);
      const image = await createImageBitmap(new Blob([bytes], {type:'image/png'}));
      const canvas = document.createElement('canvas');
      canvas.width = image.width;
      canvas.height = image.height;
      const ctx = canvas.getContext('2d');
      ctx.drawImage(image, 0, 0);
      image.close();
      return ctx.getImageData(0, 0, canvas.width, canvas.height);
    };
    const a = await read('normal'), b = await read('preview');
    if (a.width !== b.width || a.height !== b.height || !a.data.every((v, i) => b.data[i] === v))
      throw Error('Save preview differs from normal screenshot');
    if (a.data.every((v, i) => a.data[i % 4] === v)) throw Error('Empty screenshot sample');
    return a.width * a.height;
  });
  await snap('resumed');
  const revision = await page.evaluate(() => document.documentElement.dataset.revision);
  const result = {revision, visits, idle: {steps, maxStepMs, heapKiB}, writes, preview, matchedPixels};
  fs.writeFileSync(path.join(out, 'levels.json'), JSON.stringify(result, null, 2) + '\n');
  console.log('PASS generated and revisited levels, idle collection, saves, backups and resume', JSON.stringify(result));
};
