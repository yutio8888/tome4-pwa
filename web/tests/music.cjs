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
  const playing = name => page.waitForFunction(cue => {
    const t = music.playing.get(cue);
    return !!music.error || (t?.sources.size && t.until > music.context.currentTime);
  }, name);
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
  // Verify actual samples, two concurrent layers, continuity and looping.
  await page.evaluate(() => {
    const track = music.playing.get('The saga begins.ogg');
    const sample = [...track.sources][0].buffer;
    if (!sample.getChannelData(0).some(v => Math.abs(v) > 0.00001)) throw Error('No music signal');
    if (sample.length > 16384 || effects.enabled) throw Error('Unexpected audio state');
    window.oldTrack = track;
    Module.onMusic('The saga begins.ogg\nweather/rain.ogg');
  });
  await playing('weather/rain.ogg');
  assert.ok(await page.evaluate(() => music.playing.size === 2 &&
    music.playing.get('The saga begins.ogg') === window.oldTrack));
  await page.waitForFunction(() => window.oldTrack.until > 3.5 && window.oldTrack.sources.size > 0);
  await page.evaluate(() => Module.onMusic('The saga begins.ogg'));
  await page.waitForFunction(() => music.playing.size === 1);
  await tool('#sound');
  await page.waitForFunction(() => effects.enabled && effects.cache.size);
  await tool('#sound');
  assert.ok(await page.evaluate(() => music.enabled && music.playing.size === 1 && !effects.enabled));
  await page.evaluate(() => Module.onMusic('absent.ogg'));
  await page.waitForFunction(() => !music.playing.size && !music.wanted.size);
  assert.ok(await page.evaluate(() => window.oldTrack.stopped && !window.oldTrack.sources.size &&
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
    assert.ok(await page.evaluate(() => window.oldTrack.stopped && !window.oldTrack.sources.size &&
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
