'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {addon, graphics, sizedArchive, zip} = require('./addon-fixtures.cjs');

const MiB = 1024 * 1024;
const archive = '/game/tome-gfx.team';
const pkg = (name, files) => ({name, mimeType:'application/octet-stream', buffer:zip(files, {stored:true})});

// Attest from inside Lua after mounting. No shipped or player artwork is
// inspected. Both the tiny image and the Lua marker come from the fixture.
const probe = addon('tileprobe');
probe['hooks/load.lua'] = [
  'local present = fs.exists("/data/gfx/qa.lua")',
  'if core.browser.gfx then',
  '  assert(present and dofile("/data/gfx/qa.lua") == "synthetic")',
  '  assert(core.display.loadImage("/data/gfx/shockbolt/npc/qa.png"))',
  'else assert(not present) end',
  'print("QA gfx "..config.settings.tome.gfx.tiles)'
].join('\n');

function fixtures(dir, large) {
  return [
    {...sizedArchive(dir, 'tome-gfx.team', graphics(), (large ? 300 : 17) * MiB, 'data/gfx/test.bin'),
      path:archive},
    {...sizedArchive(dir, 'tome-tileprobe.teaa', probe, (large ? 1748 : 1) * MiB, 'data/test.bin'),
      path:'/game/addons/tome-tileprobe.teaa'}
  ];
}

function verifyPages(packages) {
  const fs = Module.FS;
  for (const {path, bytes, start} of packages) {
    if (fs.stat(path).size !== bytes || fs.analyzePath(path).object.contents?.length)
      throw Error('Unexpected MEMFS allocation or length for ' + path);
    const stream = fs.open(path, 'r');
    try {
      const block = new Uint8Array(340021);
      for (const pos of [start, 128 * 1024 - 1, bytes / 2 - 3, bytes - block.length - 4096, start + 23]) {
        const n = fs.read(stream, block, 0, block.length, pos);
        if (n !== block.length || !block.every((v,i) => v === ((pos + i - start) & 255)))
          throw Error('Wrong bytes at offset ' + pos);
      }
      if (fs.read(stream, block, 0, 10, bytes - 4) !== 4 || fs.read(stream, block, 0, 1, bytes) !== 0)
        throw Error('Unexpected end-of-file behavior');
    } finally {
      fs.close(stream);
    }
  }
}

module.exports = async function testGraphics({page, url, desktop, out, large, log, lines, prompts,
    wait, snap, click, tap, ready, tool, result, stored, select, finish, apply, restart, checkLayout}) {
  const resident = () => page.evaluate(path => Module.FS.analyzePath(path).exists, archive);
  const enter = async (tiles, resume) => {
    const since = lines.length;
    if (desktop) await page.keyboard.press('Enter');
    else await tap(404, resume ? 94 : 116);
    await log(new RegExp('QA gfx ' + tiles), since);
    await log(new RegExp('Tileset: ' + tiles), since);
    await log(/done loading module.*Age of Ascendancy/, since);
    if (resume) await page.waitForFunction(() => scene === 2);
    await wait(800);
  };
  const reload = async () => { await page.reload(); await ready(); };
  const temporary = fs.mkdtempSync(path.join(out, 'fixtures-'));
  try {
    assert.match(await page.locator('#addon-instructions').innerText(), /\.team.*2 GiB/);
    await select(pkg('tome.team', {'mod/init.lua':'error("must not run")'}));
    await apply();
    assert.match(await result(), /游戏本体/);
    assert.deepEqual(await stored(), []);

    const [gfx, mod] = fixtures(temporary, large);
    await select(gfx.file, mod.file);
    await checkLayout();
    const start = Date.now();
    await apply();
    assert.match(await result(), /已导入 2/);
    console.log('Imported', gfx.bytes + mod.bytes, 'bytes in', Date.now() - start, 'ms');
    assert.deepEqual(await stored(), [['tileprobe','1.0.0',true], ['gfx','',true]]);
    assert.equal(await resident(), false);
    if (large) {
      await select(pkg('extra.teaa', addon('extra')));
      await apply();
      assert.match(await result(), /2 GiB/);
      assert.equal((await stored()).length, 2);
    }
    await checkLayout();
    await snap('installed');
    await restart();
    assert.equal(await resident(), true);
    await page.evaluate(verifyPages, large ? [gfx,mod] : [gfx]);
    await enter('shockbolt', false);
    if (!desktop) {
      await require('./mobile-birth.cjs')({page, tap, log, name:'Graphics'});
      await tap(853,30);
      await tap(385,87);
      await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
      assert.deepEqual(await page.evaluate(() => [...Characters.addonIds(Module.FS)]), ['tileprobe']);
      await tap(853,30);
      await tap(385,123);
      await click('#addons');
      assert.match(await page.locator('#addon-list').innerText(), /已挂载/);
      await snap('in-game');
    }
    await page.goto(url + '?safe=1&debug=1');
    await ready();
    await page.waitForSelector('#addon-safe');
    assert.equal(await resident(), false);
    await finish('[aria-label="停用 原版图形包"]');
    await checkLayout();
    await restart();
    assert.equal(await resident(), false);
    await enter('open_art', !desktop);
    await reload();
    await tool('#addons');
    assert.equal(await page.locator('#addon-required').isVisible(), false);
    await finish('[aria-label="启用 原版图形包"]');
    await restart();
    await enter('shockbolt', !desktop);
    await reload();
    await tool('#addons');
    if (!large) {
      await select(pkg('tome-1.7.6-gfx.team', graphics()));
      prompts.push({pattern:/替换/, ok:true});
      await apply();
      assert.deepEqual((await stored())[1], ['gfx','1.7.6',true]);
      await restart();
      await tool('#addons');
    }
    prompts.push({pattern:/恢复|Open Art/, ok:true});
    await finish('[aria-label="移除 原版图形包"]');
    assert.ok(await page.evaluate(async () => !(await addons.store.read('gfx:tome'))));
    await restart();
    assert.equal(await resident(), false);
    await enter('open_art', !desktop);
    console.log('PASS local graphics overlay, paged reads, safe start, disable, re-enable and removal');
  } finally {
    fs.rmSync(temporary, {recursive:true, force:true});
  }
};

module.exports.fixtures = fixtures;
