#!/usr/bin/env node
'use strict';
const assert = require('node:assert/strict');
const {root, serve, launch, clickTool} = require('./driver.cjs');
const path = require('node:path');
const {pathToFileURL} = require('node:url');
const name = process.argv[2] || 'chromium';
const file = process.argv.includes('--standalone');
const fallback = process.argv.includes('--fallback');

async function run() {
  const server = file ? null : serve();
  let browser;
  try {
    const url = file ? pathToFileURL(path.join(root, 'build/web/ToME4-1.7.6-OpenArt.html')).href : await server.url;
    browser = await launch(name);
    const page = await browser.newPage();
    if (fallback) await page.addInitScript(() => {
      window.decodeAttempts = 0;
      AudioContext.prototype.decodeAudioData = async () => {
        decodeAttempts++;
        throw new DOMException('Ogg decoding unavailable', 'EncodingError');
      };
    });
    const errors = [], played = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('console', msg => {
      const text = msg.text();
      if (/^Audio unavailable|^Sound unavailable|^Lua Error:/.test(text)) errors.push(text);
      if (/^\[SFX\]/.test(text)) played.push(text.split(' ')[1]);
    });
    await page.goto(url + '?debug=1');
    const sound = page.locator('#sound');
    await page.waitForSelector('#sound:enabled', {state:'attached'});
    assert.equal(await sound.getAttribute('aria-pressed'), 'false');
    assert.ok(await page.evaluate(() => !effects.context));
    await clickTool(page, 'sound');
    await page.waitForFunction(() => effects.context?.state === 'running' || sound.disabled, null, {timeout:12000});
    assert.deepEqual(errors, []);
    await page.waitForFunction(() => !effects.pending);
    assert.equal(await sound.getAttribute('aria-pressed'), 'true');
    const count = await page.evaluate(async () => {
      // Generate each supported effect once, including cues absent from the
      // first map. Check actual signal and duration without playing the set.
      if (effects.cache.size || effects.active.size || await effects.play('ui/subtle_button_sound') ||
          effects.cache.size || effects.last.size) throw new Error('Unexpected UI sound');
      let count = 0;
      for (const cue of effects.clips.keys()) {
        const clip = await effects.sample(cue);
        if (clip.duration <= 0 || clip.duration > 20 ||
            !clip.getChannelData(0).some(value => Math.abs(value) > 0.0001)) {
          throw new Error('Unexpected sound content: ' + cue);
        }
        count++;
      }
      if (effects.cache.size > 24 || effects.cacheBytes > 16 * 1024 * 1024) throw new Error('Unbounded sound cache');
      if (await effects.play('ambient/missing')) throw new Error('Unknown cue accepted');
      if (!await effects.play('actions/punch%d', 0.8, 0.7, 3, 2, 1, 4)) throw new Error('Missing numbered variant');
      if (!await effects.play('talents/chop')) throw new Error('Missing talent');
      if (!await effects.play('ambient/forest/wind4', .9, 1.5, 0, 0, 0, 0, 'wind') ||
          await effects.play('ambient/forest/wind2', 1, 1, 0, 0, 0, 0, 'wind'))
        throw new Error('Ambient channel overlap');
      if (!await effects.play('ambient/door_creaks/icedoor-break')) throw new Error('Missing door cue');
      return count;
    });
    assert.equal(count, 202);
    if (fallback) assert.equal(await page.evaluate(() => window.decodeAttempts), 0);
    assert.ok(await page.evaluate(async () => {
      const a = await effects.synthesize('actions/punch1');
      const b = await effects.synthesize('actions/punch2');
      return a.getChannelData(0).some((v, i) => v !== b.getChannelData(0)[i]);
    }));
    assert.deepEqual(errors, []);
    assert.match(played[0], /^actions\/punch[1-4]$/);
    assert.equal(played[1], 'talents/chop');
    assert.ok(!played.includes('ui/subtle_button_sound'));
    await clickTool(page, 'sound');
    assert.ok(await page.evaluate(async () =>
      !effects.enabled && !effects.active.size && !effects.ambient.size && !await effects.play('actions/wear')));
    assert.equal(await page.evaluate(() => document.activeElement.id), 'canvas');
    await clickTool(page, 'sound');
    await page.waitForFunction(() => effects.context.state === 'running' && !effects.pending);
    await clickTool(page, 'sound');
    assert.deepEqual(errors, []);
    console.log(name, fallback ? 'decoder blocked' : 'synthesized', 'sound PASS •', count, 'effects rendered, variants, mute, resume');
  } finally {
    await browser?.close();
    server?.close();
  }
}

run().catch(error => {console.error(error); process.exitCode = 1;});
