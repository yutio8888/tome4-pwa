'use strict';

const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const {zip} = require('./addon-fixtures.cjs');

// Real Vorbis decoding, with short, non-musical test noise only.
const noise = execFileSync('ffmpeg', ['-v','error','-f','lavfi','-i',
  'anoisesrc=color=pink:sample_rate=44100:duration=0.22:amplitude=0.02:seed=18',
  '-c:a','libvorbis','-f','ogg','pipe:1']);
const pkg = (name, files, stored = false) => ({name, mimeType:'application/octet-stream',
  buffer:zip(files, {stored, descriptor:!stored})});
const ignored = {'mod/init.lua':'error("base must not run")', 'data/sound/actions/coins.lua':'error("never")',
  'data/sound/unused.ogg':'ignore this', 'data/music/example.ogg':'not part of effects'};
const game = pkg('tome.team', {...ignored, 'data/sound/actions/coins.ogg':noise,
  'data/sound/talents/chop.ogg':noise}, true);
const engine = pkg('te4-1.7.6.teae', {...ignored, 'data/sound/ui/subtle_button_sound.ogg':noise});
const replacement = pkg('tome-1.7.6.team', {...ignored, 'data/sound/actions/punch1.ogg':noise});
const bg = pkg('tome-music.team', {'data/music/noise.ogg':noise});

module.exports = async function testSound({page, url, desktop, prompts, snap, tool, select, result,
    finish, apply, restart, ready, checkLayout}) {
  const button = '[aria-label="移除 原版按钮音效"]';
  const current = () => page.evaluate(() => [...effects.local.keys()].sort());
  const records = () => page.evaluate(async () => Promise.all((await addons.store.list()).map(async item =>
    [item.key, item.enabled, item.bytes, (await addons.store.read(item.key)).size, item.modules.length])));
  const toggle = async () => {
    await tool('#sound');
    await page.waitForFunction(() => !effects.pending);
  };
  assert.deepEqual(await current(), []);
  await select(game, engine);
  assert.ok(await page.locator('#addon-extract').isVisible());
  assert.ok(await page.locator('#addon-trust').isHidden());
  await checkLayout();
  await snap('review');
  await apply();
  assert.match(await result(), /已提取 3 个音效/);
  const initial = [['sfx:boot',true,noise.length,noise.length,0],
    ['sfx:tome',true,noise.length*2,noise.length*2,0]];
  assert.deepEqual(await records(), initial);
  assert.deepEqual(await current(), []);
  await checkLayout();
  await snap('installed');
  await restart();
  assert.deepEqual(await current(), ['actions/coins','talents/chop','ui/subtle_button_sound']);
  assert.ok(await page.evaluate(() => !effects.enabled && !effects.context && !music.archive &&
    !effects.cache.size && !addons.safe && !addons.changed && !Module.FS.analyzePath('/game/modules/tome.team').exists));
  await toggle();
  const report = await page.evaluate(async () => {
    // Previously imported engine archives must not re-enable button clicks.
    if (await effects.play('ui/subtle_button_sound') || effects.cache.has('ui/subtle_button_sound'))
      throw Error('Unexpected local UI click');
    const original = await effects.sample('actions/coins');
    const button = await effects.sample('ui/subtle_button_sound');
    const fallback = await effects.sample('actions/punch1');
    // A storage failure after boot must affect just one cue.
    effects.local.set('talents/chop', async () => { throw Error('Unreadable clip'); });
    const damaged = await effects.sample('talents/chop');
    return [original.duration, button.duration, fallback.duration, damaged.duration,
      [...effects.failed], effects.enabled, !!music.enabled, effects.cacheBytes];
  });
  assert.ok(report.slice(0,2).every(seconds => Math.abs(seconds - .22) < .01));
  assert.ok(Math.abs(report[2] - .146) < .01 && Math.abs(report[3] - .34) < .01);
  assert.deepEqual(report.slice(4,7), [['talents/chop'], true, false]);
  assert.ok(report[7] > 0 && report[7] < 16 * 1024 * 1024);
  await toggle();

  await tool('#addons');
  // A bad second input rolls back the whole batch without disturbing saved audio.
  await select(bg, pkg('tome.team', {'data/sound/actions/coins.ogg':'invalid'}));
  await apply();
  assert.match(await result(), /音效/);
  assert.deepEqual(await records(), initial);
  for (const ok of [false,true]) {
    await select(replacement, bg);
    prompts.push({pattern:/替换.*\n原版游戏音效/, ok});
    await apply();
    if (!ok) assert.deepEqual(await records(), initial);
  }
  assert.equal((await records()).length, 3);
  await restart();
  assert.deepEqual(await current(), ['actions/punch1','ui/subtle_button_sound']);
  assert.ok(await page.evaluate(() => music.archive.tracks.has('noise.ogg') && !music.enabled && !effects.enabled));
  await toggle();
  assert.ok(await page.evaluate(() => effects.enabled && !music.enabled));
  await toggle();
  await page.goto(url + '?safe=1&debug=1');
  await ready();
  await page.waitForSelector('#addon-safe');
  assert.deepEqual(await current(), []);
  assert.ok(await page.evaluate(() => !music.archive && !effects.enabled && addons.safe));
  await finish('[aria-label="停用 原版游戏音效"]');
  await restart();
  assert.deepEqual(await current(), ['ui/subtle_button_sound']);
  assert.ok(await page.evaluate(() => !!music.archive));
  await tool('#addons');
  await finish('[aria-label="启用 原版游戏音效"]');
  prompts.push({pattern:/静音/, ok:true});
  await finish(button);
  await restart();
  assert.deepEqual(await current(), ['actions/punch1']);
  await tool('#addons');
  prompts.push({pattern:/合成音效/, ok:true});
  await finish('[aria-label="移除 原版游戏音效"]');
  await restart();
  assert.deepEqual(await current(), []);
  assert.deepEqual((await records()).map(row => row[0]), ['music:tome']);
  await toggle();
  assert.ok(await page.evaluate(async () => effects.enabled && !!music.archive &&
    Math.abs((await effects.sample('actions/coins')).duration - .32) < .01));
  await toggle();
  console.log('PASS', desktop ? 'desktop' : 'touch',
    'local sounds, selective extraction, fallback, atomic replacement, independent music, disable and removal');
};
