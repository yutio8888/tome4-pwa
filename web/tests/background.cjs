'use strict';

// Complement the native background_cpu.py check. Simulate visibility
// changes while the browser *continues* delivering animation frames.
const assert = require('node:assert/strict');
const path = require('node:path');
const {execFileSync} = require('node:child_process');
const {launch, serveStatic} = require('./driver.cjs');

async function run(page, url) {
  const errors = [], messages = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('console', m => {
    const line = m.text();
    if (/^Aborted|Lua Error:|\[COROUTINE\] error/.test(line)) errors.push(line);
    if (/LEVEL_FIRST_FRAME|done loading module/.test(line)) messages.push(line);
  });
  const log = async pattern => {
    for (let i = 0; i < 300; ++i) {
      assert.deepEqual(errors, []);
      const match = messages.find(line => pattern.test(line));
      if (match) return match;
      await page.waitForTimeout(100);
    }
    throw Error('Missing ' + pattern);
  };
  await page.addInitScript(() => {
    let hidden = true;
    Object.defineProperty(document, 'hidden', {get:() => hidden});
    window.changeTab = value => {
      hidden = value;
      document.dispatchEvent(new Event('visibilitychange'));
    };
  });
  await page.goto(url + '?touch=0&debug=1');
  await page.waitForFunction(() => typeof resumeStartup === 'function');
  assert.ok(await page.evaluate(() => !running && !Module.FS.analyzePath('/game/modules/tome').exists));
  await page.evaluate(() => changeTab(false));
  await page.waitForFunction(() => running && scene === 0);
  await page.waitForTimeout(600);
  await page.keyboard.press('Enter');
  await log(/done loading module.*Age of Ascendancy/);
  await page.waitForTimeout(920);
  await require('./desktop-birth.cjs')({page, log, name:'Rowan'});
  await page.waitForFunction(() => scene === 2 && !saves.pending && !automatic.busy);
  console.log('PASS hidden startup deferred, visible character creation');

  // Silent, local Vorbis fixture, decoded via the actual WebAssembly API.
  const data = execFileSync('ffmpeg', ['-v','error','-f','lavfi','-i',
    'anullsrc=r=44100:cl=stereo:d=3', '-c:a','libvorbis','-f','ogg','pipe:1']);
  await page.evaluate(async bytes => {
    const file = new Blob([bytes]);
    const entry = {start:0, packed:file.size, length:file.size, method:0};
    music.archive = {file, tracks:new Map([['silent.ogg', entry]])};
    music.select(['silent.ogg']);
    const on = [music.enable(), effects.enable()];
    effects.output.gain.value = 0;
    await Promise.race([Promise.all(on), new Promise((_, reject) => {
      setTimeout(() => reject(Error('Audio start timed out: ' +
        [music.context?.state, effects.context?.state, music.error].join(' '))), 8000);
    })]);
    window.track = music.playing.get('silent.ogg');
  }, new Uint8Array(data));
  await page.waitForFunction(() => (track?.node || track?.until > 1) && effects.enabled);
  console.log('PASS streaming silent Vorbis and enabled effects');
  const committed = await page.evaluate(() => {
    window.pauseOnSave = start => {
      const before = Number(saves.lastSave);
      const notify = Module.onSaveState;
      Module.onSaveState = (saving, game) => {
        notify(saving, game);
        if (start ? saving && game : !saving && saves.writingCharacter) {
          Module.onSaveState = notify;
          queueMicrotask(() => changeTab(true));
        }
      };
      if (!Module._te4_browser_save()) throw Error('Save rejected');
      return before;
    };
    return pauseOnSave(true);
  });
  await page.waitForFunction(() => document.hidden && effects.context.state === 'suspended' &&
    music.context.state === 'suspended' && track.paused);
  const start = await page.evaluate(() => {
    window.sleeping = track.wake;
    return {frame:MainLoop.currentFrameNumber, until:music.context.currentTime, saving:saves.saving};
  });
  assert.ok(start.saving, 'caught a save between Lua yields');
  await page.setViewportSize({width:1200, height:750});
  await page.waitForTimeout(1600);
  const frozen = await page.evaluate(() => ({
    frame:MainLoop.currentFrameNumber, until:music.context.currentTime, saving:saves.saving,
    parked:track.paused && track.wake === sleeping, effects:effects.active.size, saved:Number(saves.lastSave)
  }));
  assert.deepEqual(frozen, {...start, parked:true, effects:0, saved:committed});
  await page.evaluate(() => {
    // A cached page can receive both signals, in either order.
    window.dispatchEvent(new PageTransitionEvent('pagehide', {persisted:true}));
    changeTab(false);
  });
  await page.waitForTimeout(220);
  assert.equal(await page.evaluate(() => MainLoop.currentFrameNumber), start.frame);
  await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent('pageshow', {persisted:true})));
  await page.waitForFunction(({until, committed}) => !track.paused && music.context.currentTime > until && effects.context.state === 'running' &&
    !saves.pending && !automatic.busy && Number(saves.lastSave) > committed && canvas.width === 1200,
    {until:start.until, committed});
  console.log('PASS paused open archive, no frames or audio polling, resumed save, audio and resize');

  const last = await page.evaluate(() => {
    for (let n = 0; n < 8; ++n) {
      changeTab(true);
      changeTab(true);
      changeTab(false);
      changeTab(false);
    }
    return pauseOnSave(false);
  });
  await page.waitForFunction(previous => document.hidden && Number(saves.lastSave) > previous &&
    !saves.pending && !automatic.busy && music.context.state === 'suspended', last);
  const closed = await page.evaluate(async () => {
    const copiesOk = (await copies.list())[0]?.saved === Number(saves.lastSave);
    music.disable();
    effects.disable();
    changeTab(false);
    return copiesOk && !saves.failure && !automatic.error && track.stopped && !track.wake;
  });
  assert.ok(closed);
  const advanced = await page.evaluate(async () => {
    const before = MainLoop.currentFrameNumber;
    for (let i = 0; i < 12; ++i) await new Promise(resolve => requestAnimationFrame(resolve));
    return MainLoop.currentFrameNumber - before;
  });
  assert.ok(advanced >= 11 && advanced <= 12, 'expected one active loop, got ' + advanced);
  assert.deepEqual(errors, []);
  console.log('PASS rapid switches, hidden IndexedDB commit and backup, single resumed loop');
}

(async () => {
  const server = serveStatic(path.resolve(process.argv[3] || 'build/web/site'));
  let browser;
  try {
    browser = await launch(process.argv[2] || 'firefox');
    const page = await browser.newPage({viewport:{width:1280,height:800}});
    await run(page, await server.url);
  } finally {
    await browser?.close();
    await server.close();
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
