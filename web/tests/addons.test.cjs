'use strict';
const assert = require('node:assert/strict');
const test = require('node:test');
const {File} = require('node:buffer');
const {Store, prepare, inspect, kind, checkSelection, mountPath, plan, validate, size} = require('../addons.js');
const {zip, addon, collection, graphics} = require('./addon-fixtures.cjs');
const GiB = 1024 ** 3;

const file = (bytes, name = 'user.teaa') => new File([bytes], name);
const inspectZip = (bytes, name, override) => inspect(file(bytes, name), data => {
  const text = new TextDecoder().decode(data);
  return {id:/short_name = "(.*)"/.exec(text)[1], name:'Example',
    module:/for_module = "(.*)"/.exec(text)[1], game:[1,0,0], requires:[], ...override};
});
const original = zip({...addon('first'), 'data/中文.txt':'sample'}, {stored:true});
const dlc = zip(collection('second'), {descriptor:true});

test('extensions come from metadata, including both submodules in a collection', async () => {
  const a = await inspectZip(original, 'a (1).TEAA');
  const d = await inspectZip(dlc, 'rename.teaac');
  assert.equal(mountPath(a), '/game/addons/tome-first.teaa');
  assert.equal(mountPath(d), '/game/dlcs/second.teaac');
  assert.deepEqual(d.modules.map(m => m.module), ['boot','tome']);
  assert.deepEqual(plan([], [a, d]), []);
  assert.deepEqual(plan([a, d], [{...a, bytes:a.bytes + 1}]), [a]);
  assert.throws(() => plan([], [a, a]), /重复/);
  assert.throws(() => plan([d], [{...a, modules:d.modules}]), /重复/);
  assert.throws(() => mountPath({...a, id:'../escape'}), /无效/);
  assert.equal(size(50), '50 B');
  assert.equal(size(1024), '1.0 KiB');
  assert.equal(size(2 * GiB), '2.00 GiB');
});

test('a single local graphics overlay is independent of both add-ons and saves', async () => {
  const data = graphics();
  const steam = await inspect(file(zip(data, {stored:true}), 'tome-gfx.team'), () => assert.fail('no manifest'));
  const versioned = await inspect(file(zip(data), 'tome-1.7.6-gfx (2).TEAM'));
  assert.equal(steam.type, 'gfx');
  assert.equal(steam.enabled, true);
  assert.equal(versioned.version, '1.7.6');
  assert.equal(mountPath(steam), '/game/tome-gfx.team');
  assert.deepEqual(steam.modules, []);
  assert.deepEqual(plan([steam], [versioned]), [steam]);
  assert.throws(() => plan([], [steam, versioned]), /重复/);
  await assert.rejects(inspect(file(zip(data), 'tome-1.7.5-gfx.team')), /1\.7\.6/);
  await assert.rejects(inspect(file(original, 'tome-gfx.team')), /游戏本体/);
  await assert.rejects(inspect(file(zip({'data/gfx/qa.lua':'return 1'}), 'tome.team')), /音效/);
  for (const extra of ['data/music/empty.txt', 'data/gfx/open_art/abc.lua', 'mod/init.lua', 'data/ai.lua']) {
    await assert.rejects(inspect(file(zip({...data, [extra]:'x'}), 'tome-gfx.team')), /原版 GFX/);
  }
});

// Synthetic identification packet. Browser tests separately decode noise.
function vorbisHeader() {
  const header = Buffer.alloc(58);
  header.write('OggS');
  header[5] = 2;
  header[26] = 1;
  header[27] = 30;
  header[28] = 1;
  header.write('vorbis', 29);
  header[39] = 2;
  header.writeUInt32LE(44100, 40);
  return header;
}

test('local music uses indexed Blob ranges, never a game or add-on mount', async () => {
  const header = vorbisHeader();
  const data = {'data/':'','data/music/':'','data/music/one.ogg':header,'data/music/weather/rain.ogg':header};
  const bytes = zip(data, {stored:true});
  const original = file(bytes,'tome-music.team');
  const steam = await inspect(original, () => assert.fail('music should not read an add-on manifest'));
  const versioned = await inspect(file(zip(data,{descriptor:true}), 'tome-1.7.6-music (1).TEAM'));
  assert.equal(steam.type, 'music');
  assert.equal(versioned.version, '1.7.6');
  assert.equal(mountPath(steam), null);
  assert.deepEqual(steam.modules, []);
  assert.deepEqual(plan([steam], [versioned]), [steam]);
  assert.throws(() => plan([], [steam, versioned]), /重复/);
  const gfx = await inspect(file(zip(graphics()), 'tome-gfx.team'));
  plan([{...gfx, bytes:2 * GiB - original.size}], [steam]);
  assert.throws(() => plan([{...gfx, bytes:2 * GiB - original.size + 1}], [steam]), /2 GiB/);
  const store = new Store();
  store.read = async () => original;
  const {music:archive} = await store.mount(null, [steam], () => {});
  assert.deepEqual([...archive.tracks.keys()], ['one.ogg', 'weather/rain.ogg']);
  const {start, packed} = archive.tracks.get('weather/rain.ogg');
  assert.deepEqual(Buffer.from(await archive.file.slice(start,start+packed).arrayBuffer()),header);
  assert.equal((await store.mount(null, [{...steam, enabled:false}], () => {})).music, null);
  await assert.rejects(inspect(file(bytes, 'tome-1.7.5-music.team')), /1\.7\.6/);
  for (const other of [{'data/':'','data/music/':''}, {...data,'mod/init.lua':'return {}'},
      {...data,'data/music/invalid.ogg':'not audio'}, {...data,'data/gfx/empty.png':null}]) {
    await assert.rejects(inspect(file(zip(other), 'tome-music.team')), /音乐|Ogg/);
  }
  assert.throws(() => validate([{...steam, tracks:[{...steam.tracks[0],start:steam.bytes}]}]), /目录/);
  assert.throws(() => validate([{...steam, tracks:[{...steam.tracks[0],name:'../one.ogg'}]}]), /目录/);
  const damaged = Buffer.from(bytes);
  damaged[start + 12] ^= 1;
  await assert.rejects(inspect(file(damaged, 'tome-music.team')), /校验/);
});

function effectPages(frames = 4410) {
  const end = Buffer.alloc(29);
  end.write('OggS');
  end[5] = 4;
  end.writeUInt32LE(frames, 6);
  end.writeUInt32LE(1, 18);
  end[26] = end[27] = 1;
  return Buffer.concat([vorbisHeader(), end]);
}

test('extract only supported effects from game and engine packages alongside music', async () => {
  const a = effectPages(), b = effectPages(8820);
  const entries = {'mod/init.lua':'error("must never run")', 'data/gfx/not-an-effect.png':null,
    'data/sound/actions/coins.lua':'error("no Lua")', 'data/music/example.ogg':'ignored',
    'data/sound/actions/coins.ogg':a, 'data/sound/ui/subtle_button_sound.ogg':b,
    'data/sound/unknown.ogg':'ignored', 'data/sound/ambient/door_creaks/icedoor-break.ogg':b};
  const stored = zip(entries, {stored:true});
  const deflated = zip(entries, {descriptor:true});
  const noCode = () => assert.fail('audio must not run the Lua manifest reader');
  const game = await prepare(file(stored, 'tome.team'), noCode);
  const versioned = await prepare(file(deflated, 'tome-1.7.6 (2).TEAM'), noCode);
  const engine = await prepare(file(deflated, 'te4-1.7.6.teae'), noCode);
  const music = await prepare(file(zip({'data/music/one.ogg':a}), 'tome-music.team'), noCode);
  assert.equal(versioned.item.version, '1.7.6');
  assert.equal(kind(file(stored, 'te4.teae')), 'sfx');
  checkSelection([file(stored,'tome.team'),file(deflated,'te4.teae')]);
  assert.throws(() => checkSelection([file(stored,'tome.team'),file(deflated,'tome-1.7.6.team')]), /一份/);
  assert.deepEqual(plan([game.item], [versioned.item]), [game.item]);
  assert.throws(() => plan([], [game.item, versioned.item]), /重复/);
  assert.deepEqual(plan([], [game.item, engine.item, music.item]), []);
  for (const [record, expected] of [[game,Buffer.concat([a,b])], [versioned,Buffer.concat([a,b])], [engine,b]]) {
    assert.equal(record.item.type, 'sfx');
    assert.equal(record.item.bytes, expected.length);
    assert.deepEqual(Buffer.from(await record.file.arrayBuffer()), expected);
    assert.equal(mountPath(record.item), null);
    assert.deepEqual(record.item.modules, []);
  }
  const records = [engine, game, music];
  const items = records.map(entry => entry.item);
  const store = new Store();
  store.read = async key => records.find(r => r.item.key === key).file;
  const load = () => store.mount(null, items, () => {});
  const media = await load();
  assert.equal(media.music.tracks.size, 1);
  assert.equal(media.effects.size, 3);
  assert.deepEqual(Buffer.from(await media.effects.get('actions/coins')()), a);
  assert.deepEqual(Buffer.from(await media.effects.get('ui/subtle_button_sound')()), b);
  engine.item.enabled = false;
  assert.equal((await load()).effects.size, 2);
  game.file = new Blob([b,a]);
  await assert.rejects((await load()).effects.get('actions/coins')(), /校验/);
  game.file = null;
  assert.equal((await load()).effects.size, 0);
  store.read = async key => {
    if (key === game.item.key) throw Error('lost effects');
    return music.file;
  };
  assert.equal((await load()).effects.size, 0);
  assert.equal((await load()).music.tracks.size, 1);
});

test('reject bad effect archives and inconsistent clip indexes before playback', async () => {
  const cue = 'data/sound/actions/coins.ogg';
  const audio = effectPages();
  const pkg = zip({[cue]:audio}, {stored:true});
  const {item} = await prepare(file(pkg, 'tome.team'));
  for (const [name, message] of [['tome-1.7.5.team',/1\.7\.6/], ['te4-1.7.5.teae',/1\.7\.6/],
    ['te4.teae',/按钮/], ['tome-music.team',/音乐/], ['tome-gfx.team',/图形/]])
    await assert.rejects(prepare(file(pkg, name)), message);
  for (const bad of [Buffer.alloc(90), vorbisHeader(), effectPages(44100*21),
    Buffer.concat([audio,audio]), Buffer.alloc(256*1024+1)]) {
    await assert.rejects(prepare(file(zip({[cue]:bad}), 'tome.team')), /Ogg|音效/);
  }
  await assert.rejects(prepare(file(zip({'../other':'no',[cue]:audio}), 'tome.team')), /路径/);
  const corrupt = Buffer.from(pkg);
  corrupt[corrupt.indexOf(audio)+12] ^= 1;
  await assert.rejects(prepare(file(corrupt, 'tome.team')), /校验/);
  const first = item.clips[0];
  for (const change of [{cue:'other/name'}, {cue:'ui/subtle_button_sound'}, {start:1}, {length:501}, {crc:-1}])
    assert.throws(() => validate([{...item, clips:[{...first,...change}]}]), /音效目录/);
  assert.throws(() => validate([{...item, clips:[first, first]}]), /音效目录/);
  assert.throws(() => validate([{...item, key:'addon:tome:other'}]), /音效目录/);
});

test('stream and CRC-check large stored and deflated entries without buffering the whole file', async () => {
  const length = 6 * 1024 * 1024;
  for (const stored of [true, false]) {
    const bytes = zip({...addon('big'), 'data/large.bin':length}, {stored});
    const src = file(bytes);
    const ranges = [];
    const wrapped = {size:src.size, name:src.name, slice(start, end) {
      const chunk = src.slice(start, end);
      chunk.arrayBuffer = () => {
        ranges.push(chunk.size);
        return Blob.prototype.arrayBuffer.call(chunk);
      };
      return chunk;
    }};
    const info = await inspect(wrapped, () => ({id:'big', module:'tome', game:[1,7,6]}));
    assert.equal(info.id, 'big');
    assert.ok(Math.max(...ranges) <= 4 * 1024 * 1024);
    if (stored) {
      bytes[length - 1] ^= 1;
      await assert.rejects(inspectZip(bytes), /校验/);
    }
  }
});

test('fail before mounting partial, unsafe or incompatible archives', async () => {
  assert.throws(() => kind(file(original, 'file.teeac')), /teaac/);
  assert.equal(kind({size:2 * GiB, name:'big.teaa'}), 'addon');
  assert.throws(() => kind({size:2 * GiB + 1, name:'too-big.teaac'}), /2 GiB/);
  checkSelection([{size:GiB, name:'big.teaa'}, {size:GiB, name:'tome-gfx.team'}]);
  assert.throws(() => checkSelection([{size:GiB + 1, name:'big.teaa'}, {size:GiB, name:'a.teaac'}]), /2 GiB/);
  await assert.rejects(inspectZip(original.subarray(0, -8)), /目录/);
  await assert.rejects(inspectZip(original, 'file.teaac'), /子模块/);
  await assert.rejects(inspectZip(dlc), /init.lua/);
  await assert.rejects(inspectZip(zip({'init.lua':''})), /说明文件为空/);
  await assert.rejects(inspectZip(original, undefined, {module:'other'}), /模块/);
  await assert.rejects(inspectZip(original, undefined, {id:'bad/path'}), /模块/);
  await assert.rejects(inspectZip(original, undefined, {game:[1,8,0]}), /版本/);
  for (const name of ['../other', 'dir//init.lua', '/root', 'a\\b']) {
    await assert.rejects(inspectZip(zip({...addon('ok'), [name]:'x'})), /路径/);
  }
  const broken = Buffer.from(original);
  broken[broken.indexOf('sample')] ^= 1;
  await assert.rejects(inspectZip(broken), /校验/);
  const changed = Buffer.from(original);
  changed[30] ^= 1;
  await assert.rejects(inspectZip(changed), /损坏/);
  const encrypted = Buffer.from(original);
  encrypted[encrypted.indexOf('PK\x01\x02') + 8] |= 1;
  await assert.rejects(inspectZip(encrypted), /加密/);
});

test('limit the active set, mount exact bytes, roll back on read or write failure', async () => {
  const items = await Promise.all([inspectZip(original), inspectZip(dlc, 'x.teaac')]);
  const big = items.map(item => ({...item, bytes:GiB}));
  validate(big);
  big[1].bytes++;
  assert.throws(() => validate(big), /2 GiB/);
  big[1].enabled = false;
  validate(big);
  const gfx = await inspect(file(zip(graphics()), 'tome-gfx.team'));
  plan(big, [{...gfx, bytes:GiB}]);
  assert.throws(() => plan(big, [{...gfx, bytes:GiB + 1}]), /2 GiB/);
  const store = new Store(), mounted = new Map();
  const fs = {
    analyzePath:path => ({exists:mounted.has(path)}),
    unlink:path => mounted.delete(path),
    writeFile:(path, data) => mounted.set(path, Buffer.from(data))
  };
  const mount = () => store.mount(fs, items, () => {});
  store.read = async () => file(original);
  await assert.rejects(mount(), /完整/);
  assert.equal(mounted.size, 0);
  const stale = Buffer.from(dlc);
  stale[stale.length - 1] ^= 1;
  store.read = async key => file(key === items[0].key ? original : stale);
  await assert.rejects(mount(), /不符/);
  assert.equal(mounted.size, 0);
  store.read = async key => file(key === items[0].key ? original : dlc);
  const write = fs.writeFile;
  fs.writeFile = (path, data) => {
    write(path, data);
    if (mounted.size > 1) throw Error('out of memory');
  };
  await assert.rejects(mount(), /memory/);
  assert.equal(mounted.size, 0);
  fs.writeFile = write;
  items[1].enabled = false;
  await mount();
  assert.deepEqual([...mounted], [[mountPath(items[0]), original]]);
  await assert.rejects(mount(), /重名/);
  assert.equal(mounted.size, 1);
});
