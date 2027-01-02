'use strict';
const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const {zip} = require('./addon-fixtures.cjs');

// Non-musical test noise. No game recordings or personal files are used.
function fixture(name, stored) {
  const sample = execFileSync('ffmpeg', ['-v', 'error', '-f', 'lavfi', '-i',
    'anoisesrc=color=pink:sample_rate=44100:duration=3.25:amplitude=0.01:seed=215',
    '-ac', '2', '-c:a', 'libvorbis', '-f', 'ogg', 'pipe:1']);
  const files = {'data/':'', 'data/music/':'', 'data/music/weather/':''};
  for (const cue of ['The saga begins.ogg', 'Rainy Day.ogg', 'weather/rain.ogg'])
    files['data/music/' + cue] = sample;
  return {name, mimeType:'application/octet-stream', buffer:zip(files, {stored, descriptor:!stored})};
}

module.exports = async function testMusic({page, url, desktop, errors, log, prompts, wait, snap,
    tap, ready, tool, result, stored, select, finish, apply, restart, checkLayout}) {
  const hidden = () => page.evaluate(() => document.querySelector('#music').hidden);
  const fallback = process.argv.includes('--no-music-worker');
  if (fallback) await page.addInitScript(() => { window.Worker = undefined; });
  const playing = async (name, threaded = !fallback) => {
    await page.waitForFunction(cue => {
      const track = music.playing.get(cue);
      return music.error || (track?.node || (track?.sources?.size && track.until > music.context.currentTime));
    }, name);
    assert.equal(await page.evaluate(() => music.error), '');
    assert.equal(await page.evaluate(() => !!music.worker), threaded);
    await page.evaluate(cue => {
      const track = music.playing.get(cue);
      const signal = window.signal = music.context.createAnalyser();
      (track.node || music.output).connect(signal);
    }, name);
    await page.waitForFunction(() => {
      const samples = new Float32Array(signal.fftSize);
      signal.getFloatTimeDomainData(samples);
      return samples.some(value => Math.abs(value) > .00001);
    });
    await page.evaluate(cue => {
      (music.playing.get(cue).node || music.output).disconnect(signal);
      delete window.signal;
    }, name);
  };
  assert.ok(await hidden());
  await select(fixture('tome-music.team', true));
  await apply();
  assert.match(await result(), /已导入 1/);
  assert.match(await page.locator('#addon-list').innerText(), /3 首/);
  assert.deepEqual(await stored(), [['music','',true]]);
  await checkLayout();
  await snap('installed');
  await restart();
  assert.ok(!await hidden());
  assert.deepEqual(await page.evaluate(() => [...music.wanted]), ['The saga begins.ogg']);
  assert.ok(await page.evaluate(() => !music.context && !effects.context &&
    !Module.FS.analyzePath('/game/tome-music.team').exists));
  if (!desktop) {
    await tap(402,186); // Settings & Tools
    await tap(382,123); // Web Settings
    await tap(380,274); // Music
    await page.waitForFunction(() => music.enabled && !effects.enabled && toolsInMenu);
    await snap('web-settings');
    await tap(735,380);
    await page.waitForFunction(() => scene === 0);
  } else await tool('#music');
  await playing('The saga begins.ogg');
  assert.deepEqual(errors, []);
  // Measure the signal on the rendering thread, not just the JS playhead.
  // This spans the 3.25-second loop boundary and exceeds the worker queue.
  if (process.argv.includes('--stall')) {
    await page.evaluate(async () => {
      const url = 'data:text/javascript;charset=utf-8,' + encodeURIComponent(`
        class Meter extends AudioWorkletProcessor {
          constructor() {
            super();
            this.frames = this.gap = this.max = 0;
          }
          process(inputs) {
            const samples = inputs[0][0];
            const live = samples && samples.some(v => Math.abs(v) > .000001);
            if (live || this.frames) {
              this.frames += 128;
              this.gap = live ? 0 : this.gap + 128;
              this.max = Math.max(this.gap, this.max);
              if (this.frames % 4096 === 0)
                this.port.postMessage({elapsed:this.frames / sampleRate, gap:this.max / sampleRate});
            }
            return true;
          }
        }
        registerProcessor('test-meter', Meter);
      `);
      await music.context.audioWorklet.addModule(url);
      const meter = window.meter = new AudioWorkletNode(music.context, 'test-meter');
      meter.port.onmessage = e => { window.level = e.data; };
      music.output.connect(meter);
      meter.connect(music.context.destination);
    });
    await page.waitForFunction(() => window.level?.elapsed > .2);
    if (fallback) await page.waitForFunction(() =>
      [...music.playing.values()][0].until - music.context.currentTime > 5);
    const seconds = fallback ? 2.35 : 4.2;
    const start = await page.evaluate(duration => {
      const end = performance.now() + duration * 1000;
      while (performance.now() < end) { /* simulate a synchronous level change */ }
      return level.elapsed;
    }, seconds);
    await page.waitForFunction(end => level.elapsed > end, start + seconds);
    if (!fallback) {
      // A busy game thread alone does not exercise starvation in the separate
      // decoder. Hold back new PCM while the audio device continues to play.
      const at = await page.evaluate(() => {
        window.delayed = [...music.playing.values()][0];
        delayed.pause(true);
        return level.elapsed;
      });
      try {
        await page.waitForFunction(t => level.elapsed >= t + 1.9, at);
      } finally {
        await page.evaluate(() => { delayed.pause(false); delete window.delayed; });
      }
      await page.waitForFunction(t => level.elapsed >= t + 2.6, at);
    }
    const gap = await page.evaluate(() => {
      music.output.disconnect(meter);
      meter.disconnect();
      return level.gap;
    });
    assert.ok(gap < .01, 'music dropped out for ' + gap + 's');
    console.log('PASS music during', seconds, 's game stall' +
      (fallback ? '' : ' and 1.9 s decoder delay') + ', longest silence', gap);
  }
  await page.evaluate(() => {
    window.oldTrack = music.playing.get('The saga begins.ogg');
    if (effects.enabled) throw Error('Unexpected audio state');
    Module.onMusic('The saga begins.ogg\nweather/rain.ogg');
  });
  await playing('weather/rain.ogg');
  assert.ok(await page.evaluate(() => music.playing.size === 2 &&
    music.playing.get('The saga begins.ogg') === window.oldTrack));
  await page.waitForFunction(() => music.context.currentTime > 3.5 && !window.oldTrack.stopped);
  await page.evaluate(() => Module.onMusic('The saga begins.ogg'));
  await page.waitForFunction(() => music.playing.size === 1);
  await tool('#sound');
  await page.waitForFunction(() => effects.enabled && effects.context.state === 'running');
  await tool('#sound');
  assert.ok(await page.evaluate(() => music.enabled && music.playing.size === 1 && !effects.enabled));
  await page.evaluate(() => Module.onMusic('absent.ogg'));
  await page.waitForFunction(() => !music.playing.size && !music.wanted.size);
  assert.ok(await page.evaluate(() => window.oldTrack.stopped && !window.oldTrack.sources?.size &&
    music.enabled && !music.error && musicButton.title.includes('暂无匹配曲目')));
  await page.evaluate(() => Module.onMusic('The saga begins.ogg'));
  await playing('The saga begins.ogg');
  await page.evaluate(() => { window.oldTrack = music.playing.get('The saga begins.ogg'); });
  console.log('PASS music streaming, loop, layered playback, independent effects');
  if (!desktop) {
    await tap(402,116);
    await page.waitForFunction(() => addons.loaded.has('tome'));
    await wait(900);
    await require('./mobile-birth.cjs')({page, tap, log, name:'Audio'});
    await playing('Rainy Day.ogg');
    assert.deepEqual(errors, []);
    assert.ok(await page.evaluate(() => window.oldTrack.stopped && !window.oldTrack.sources?.size &&
      !music.playing.has('The saga begins.ogg')));
    await tap(853,30);
    await tap(385,87);
    await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
    assert.deepEqual(await page.evaluate(() => [...Characters.addonIds(Module.FS)]), ['chn-mod']);
    await page.reload();
    await ready();
    await tool('#music');
    await tap(425,94);
    await page.waitForFunction(() => scene === 2);
    await playing('Rainy Day.ogg');
    assert.deepEqual(errors, []);
    await snap('resumed');
    await page.waitForFunction(() => !saves.pending && !saves.failure);
    console.log('PASS actual scene change, save without add-on dependency, restored map music');
  }
  await page.goto(url + '?safe=1&debug=1');
  await ready();
  await page.waitForSelector('#addon-safe');
  assert.ok(await hidden());
  await finish('[aria-label="停用 原版音乐包"]');
  await restart();
  assert.ok(await hidden());
  if (!desktop) {
    await tap(425,94);
    await page.waitForFunction(() => scene === 2);
    await tap(853,30);
    await tap(385,87);
    await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
    assert.deepEqual(await page.evaluate(() => [...Characters.addonIds(Module.FS)]), ['chn-mod']);
    await page.reload();
    await ready();
  }
  await tool('#addons');
  await finish('[aria-label="启用 原版音乐包"]');
  await select(fixture('tome-1.7.6-music.team', false));
  prompts.push({pattern:/替换/,ok:true});
  await apply();
  assert.deepEqual(await stored(), [['music','1.7.6',true]]);
  await restart();
  await tool('#music');
  await playing('The saga begins.ogg');
  if (!fallback) {
    // Exercise both mid-playback failure paths on the Deflate archive.
    // A dead worker/worklet must not leave a silent, apparently enabled UI.
    assert.ok(await page.evaluate(failWorker => {
      const track = music.playing.get('The saga begins.ogg');
      if (failWorker) music.worker.dispatchEvent(new ErrorEvent('error', {message:'test decoder failure'}));
      // Chromium delivers 'error' and Firefox 'processorerror' to this property.
      else track.node.onprocessorerror(new ErrorEvent('processorerror'));
      return track.stopped && !music.worker && music.enabled && music.playing.size === 1;
    }, desktop));
    await playing('The saga begins.ogg', false);
    console.log('PASS music recovery after', desktop ? 'decoder error' : 'processor error');
  }
  await tool('#music');
  assert.ok(await page.evaluate(() => !music.enabled && !music.playing.size));
  await tool('#addons');
  prompts.push({pattern:/移除本地音乐包/,ok:true});
  await finish('[aria-label="移除 原版音乐包"]');
  assert.deepEqual(await stored(), []);
  assert.ok(await page.evaluate(async () => !(await addons.store.read('music:tome'))));
  await restart();
  assert.ok(await hidden());
  console.log('PASS music safe start, disable, replace with Deflate, mute, remove and restart');
};

module.exports.fixture = fixture;
