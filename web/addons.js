'use strict';

// Browser-only package store. Never unpack user paths into the game or save
// directories. Main game and engine packages only supply selected sound bytes.
const WebAddons = (() => {
  const MiB = 1024 * 1024;
  const GiB = 1024 * MiB, enabledLimit = 2 * GiB;
  const windowBytes = 4 * MiB;
  const effectLimit = 256 * 1024, effectsLimit = 16 * MiB;
  const gameSource = /^tome(?:-(\d+\.\d+\.\d+))?(?:-nomusic)?(?: \(\d+\))?\.team$/i;
  const engineSource = /^te4(?:-(\d+\.\d+\.\d+))?(?: \(\d+\))?\.teae$/i;
  const size = bytes => bytes < 1024 ? bytes + ' B' : bytes < MiB ?
    (bytes / 1024).toFixed(1) + ' KiB' : bytes < GiB ?
      (bytes / MiB).toFixed(1) + ' MiB' : (bytes / GiB).toFixed(2) + ' GiB';
  const crcTable = Uint32Array.from({length:256}, (_, i) => {
    for (let bit = 0; bit < 8; ++bit) i = (i >>> 1) ^ (i & 1 ? 0xedb88320 : 0);
    return i;
  });

  function updateCRC(crc, bytes) {
    for (let i = 0; i < bytes.length; i++) crc = (crc >>> 8) ^ crcTable[(crc ^ bytes[i]) & 255];
    return crc;
  }

  // The end of a ZIP includes its central directory and entry checksums.
  // Remember a bounded sample to catch stale or truncated browser Blobs on
  // restart without re-reading several GiB. Import checks every retained entry.
  const tailBytes = 65557;
  const crc32 = bytes => ~updateCRC(-1, bytes) >>> 0;

  function check(value, message = '压缩包损坏或不完整，请重新下载。') {
    if (!value) throw new Error(message);
  }

  function kind(file) {
    check(/\.(teaa|teaac|team|teae)$/i.test(file.name), '请选择 .teaa 插件、.teaac DLC、.team 游戏包或 .teae 引擎包。');
    check(Number.isSafeInteger(file.size) && file.size >= 22);
    check(file.size <= enabledLimit, '单个文件不能超过 2 GiB。');
    if (gameSource.test(file.name) || /\.teae$/i.test(file.name)) return 'sfx';
    if (/\.team$/i.test(file.name)) return /^tome-(?:\d+\.\d+\.\d+-)?music\b/i.test(file.name) ? 'music' : 'gfx';
    return /\.teaac$/i.test(file.name) ? 'dlc' : 'addon';
  }

  function checkSelection(files) {
    let total = 0;
    const sources = new Set();
    for (const file of files) {
      // Game and engine archives are only sources. The final enabled size
      // is checked again after extracting the clips and resolving replacements.
      if (kind(file) === 'sfx') {
        const source = /\.teae$/i.test(file.name) ? '引擎包' : '游戏本体';
        check(!sources.has(source), '每次只能选择一份' + source + '来提取音效。');
        sources.add(source);
      } else total += file.size;
      check(total <= enabledLimit, '选择的文件超过 2 GiB，请减少数量。');
    }
  }

  function readManifest(bytes) {
    Module.addonInfo = null;
    const ok = Module.ccall('te4_browser_manifest', 'number', ['array', 'number'], [bytes, bytes.length]);
    const info = Module.addonInfo;
    Module.addonInfo = null;
    return ok && info;
  }

  // The module, music and graphics archives all use .team. Reject a
  // different payload instead of mounting the main game as an extension.
  function checkGraphics(entries, name) {
    const version = /^tome-(\d+\.\d+\.\d+)-gfx\b/i.exec(name)?.[1];
    check(!version || version === '1.7.6', '请选择与 ToME 1.7.6 配套的原版 GFX 图形包。');
    const groups = new Set();
    let images = false;
    for (const e of entries) {
      check(e.name === 'data/' || (e.name.startsWith('data/gfx/') &&
        !/^data\/gfx\/open_art(?:\/|$)/.test(e.name)),
        '请选择原版 GFX 图形包。若要导入音效，请选择游戏本体 tome.team 或 tome-1.7.6.team。');
      const group = /^data\/gfx\/shockbolt\/(npc|terrain|object)\/.+\.png$/i.exec(e.name) ||
        /^data\/gfx\/ts-gfx-(npc|terrain|object)\.lua$/i.exec(e.name);
      if (group && e.length) groups.add(group[1].toLowerCase());
      if (/\.png$/i.test(e.name) && e.length > 8) images = true;
    }
    check(images && groups.size === 3,
      '未找到完整的原版图块。请选择 tome-gfx.team 或 tome-1.7.6-gfx.team。');
    return version || '';
  }

  function checkMusic(entries, name) {
    const version = /^tome-(\d+\.\d+\.\d+)-music\b/i.exec(name)?.[1];
    check(!version || version === '1.7.6', '请选择与 ToME 1.7.6 配套的原版音乐包。');
    for (const e of entries) {
      check(e.name === 'data/' || (e.name.startsWith('data/music/') &&
        (e.name.endsWith('/') || /\.(ogg|txt)$/i.test(e.name))),
        '音乐包只支持 data/music 目录中的原版音乐。请勿选择游戏本体或混合包。');
    }
    check(entries.some(e => /\.ogg$/i.test(e.name)), '音乐包内没有 Ogg 曲目。');
    return version || '';
  }

  // Check the Vorbis identification packet without decoding the track.
  // The first page has at most 255 lacing bytes after its 27-byte header.
  function checkTrack(prefix, name) {
    const packet = 27 + prefix[26];
    const view = new DataView(prefix.buffer, prefix.byteOffset, prefix.byteLength);
    check(prefix.length >= packet + 30 && view.getUint32(0) === 0x4f676753 &&
      prefix[4] === 0 && (prefix[5] & 2) && prefix[26] && prefix[27] === 30 &&
      prefix[packet] === 1 && new TextDecoder().decode(prefix.subarray(packet + 1, packet + 7)) === 'vorbis' &&
      view.getUint32(packet + 7, true) === 0 && [1, 2].includes(prefix[packet + 11]) &&
      view.getUint32(packet + 12, true) >= 8000 && view.getUint32(packet + 12, true) <= 96000,
      name + ' 不是支持的 Ogg Vorbis 音频。');
    return view.getUint32(packet + 12, true);
  }

  // Only exact, known Lua cue names can supply one-shot audio. Never trust a
  // directory name alone, and keep the engine button in its own replaceable slot.
  function knownEffect(cue, moduleName) {
    const catalog = typeof module !== 'undefined' && module.exports ? require('./effects.js') : GameEffects;
    return catalog.clips.has(cue) && cue.startsWith('ui/') === (moduleName === 'boot');
  }

  function checkEffect(bytes, name) {
    const rate = checkTrack(bytes, name);
    const error = name + ' 的音效格式或时长不受支持。';
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.length);
    const serial = view.getUint32(14, true);
    let offset = 0, page = 0;
    // A short clip must contain a single complete, bounded Ogg stream.
    while (offset < bytes.length) {
      check(offset + 27 <= bytes.length && view.getUint32(offset) === 0x4f676753 &&
        bytes[offset + 4] === 0 && view.getUint32(offset + 14, true) === serial &&
        view.getUint32(offset + 18, true) === page, error);
      page++;
      const end = offset + 27 + bytes[offset + 26];
      check(end <= bytes.length, error);
      let next = end;
      for (let i = offset + 27; i < end; i++) next += bytes[i];
      check(next <= bytes.length, error);
      if (bytes[offset + 5] & 4) {
        const frames = view.getUint32(offset + 6, true);
        check(next === bytes.length && !view.getUint32(offset + 10, true) &&
          frames > 0 && frames <= Math.min(rate * 20, 1024 * 1024), error);
        return;
      }
      offset = next;
    }
    throw new Error(error);
  }

  // Bound retained data even for malformed deflated entries. Only known short
  // effects, manifest text and music identification headers need an output buffer.
  async function verify(data, entry, keep, progress) {
    let crc = -1, length = 0;
    const output = keep ? new Uint8Array(Math.min(keep, entry.length)) : null;
    function consume(bytes) {
      check(length + bytes.length <= entry.length);
      if (output && length < output.length) output.set(bytes.subarray(0, output.length - length), length);
      length += bytes.length;
      crc = updateCRC(crc, bytes);
    }
    if (entry.method === 0 && data instanceof Uint8Array) consume(data);
    else {
      let reader;
      try {
        let stream = (data instanceof Blob ? data : new Blob([data])).stream();
        if (entry.method === 8) stream = stream.pipeThrough(new DecompressionStream('deflate-raw'));
        reader = stream.getReader();
        for (;;) {
          const {value, done} = await reader.read();
          if (done) break;
          consume(value);
          if (progress) await progress(length / entry.length);
        }
      } catch {
        await reader?.cancel().catch(() => {});
        if (entry.method === 0) throw new Error('读取大文件失败，请检查文件或本地可用空间。');
        throw new Error('无法解压文件。请检查包是否完整，并使用支持 Deflate 的浏览器。');
      }
    }
    check(length === entry.length && (~crc >>> 0) === entry.crc, '内容校验失败，请重新下载完整文件。');
    return output;
  }

  // PhysFS consumes single-disk ZIP32 archives. Read the central directory
  // once and walk local records in disk order, including data descriptors.
  async function prepare(file, manifest = readManifest, onProgress = () => {}) {
    const type = kind(file);
    const effects = type === 'sfx';
    const engine = /\.teae$/i.test(file.name);
    const scope = engine ? 'boot' : 'tome';
    const sourceName = effects && (engine ? engineSource : gameSource).exec(file.name);
    if (effects) check(sourceName && (!sourceName[1] || sourceName[1] === '1.7.6'),
      '请选择 ToME 1.7.6 的游戏本体 tome.team 或引擎 te4.teae，可带 1.7.6 版本号。');
    const slice = async (start, end) => new Uint8Array(await file.slice(start, end).arrayBuffer());
    const view = bytes => new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const base = Math.max(0, file.size - tailBytes);
    const tail = view(await slice(base, file.size));
    let end = tail.byteLength - 22;
    while (end >= 0 && (tail.getUint32(end, true) !== 0x06054b50 ||
        end + 22 + tail.getUint16(end + 20, true) !== tail.byteLength)) end--;
    check(end >= 0, '没有找到扩展包目录。请直接选择下载的原文件。');
    const count = tail.getUint16(end + 10, true);
    const offset = tail.getUint32(end + 16, true);
    const bytes = tail.getUint32(end + 12, true);
    check(count && count < 65535 && tail.getUint32(end + 4, true) === 0 &&
      count === tail.getUint16(end + 8, true) && bytes <= 16 * MiB && offset + bytes === base + end,
      '不支持分卷、ZIP64 或目录不完整的扩展包。');
    const index = await slice(offset, offset + bytes), dir = view(index);
    const entries = [], seen = new Set();
    const decoder = new TextDecoder('utf-8', {fatal:true});
    let pos = 0, expanded = 0;
    for (let i = 0; i < count; ++i) {
      check(pos + 46 <= bytes && dir.getUint32(pos, true) === 0x02014b50);
      const flags = dir.getUint16(pos + 8, true), method = dir.getUint16(pos + 10, true);
      const packed = dir.getUint32(pos + 20, true), length = dir.getUint32(pos + 24, true);
      const n = dir.getUint16(pos + 28, true), start = dir.getUint32(pos + 42, true);
      const attrs = dir.getUint32(pos + 38, true);
      check(!(flags & ~0x80e) && (method === 0 || method === 8) && !dir.getUint16(pos + 34, true),
        '只支持未加密的存储或 Deflate 扩展包。');
      check(method !== 0 || packed === length);
      expanded += length;
      check(expanded <= 4 * GiB && length < 2 * GiB,
        '扩展解压后太大，无法在浏览器中载入。');
      check(n && n <= 1024 && pos + 46 + n <= bytes && start + 30 + packed <= offset);
      let name;
      try { name = decoder.decode(index.subarray(pos + 46, pos + 46 + n)); }
      catch { throw new Error('包内路径需要使用 UTF-8 编码。'); }
      const path = name.replace(/\/$/, '');
      check(!/[\u0000-\u001f\\:|]/.test(name) && !path.split('/').some(p => !p || p === '.' || p === '..') &&
        (attrs >>> 28) !== 10 && !seen.has(path), '包内存在重复或无效的路径。');
      seen.add(path);
      entries.push({name, method, flags, packed, length, start, n, pos, crc:dir.getUint32(pos + 16, true)});
      pos += 46 + n + dir.getUint16(pos + 30, true) + dir.getUint16(pos + 32, true);
    }
    check(pos === bytes);
    const gfxVersion = type === 'gfx' && checkGraphics(entries, file.name);
    const musicVersion = type === 'music' && checkMusic(entries, file.name);
    entries.sort((a, b) => a.start - b.start);

    // Buffer small entries together. Stream large ones directly from the
    // file so a single uncompressed asset cannot allocate the whole archive.
    let chunk = new Uint8Array(), at = -1;
    async function range(start, n) {
      check(start >= 0 && start + n <= offset);
      if (start < at || start + n > at + chunk.length) {
        at = start;
        chunk = await slice(start, Math.min(offset, start + windowBytes));
      }
      return chunk.subarray(start - at, start - at + n);
    }
    const modules = [], tracks = [], clips = [], parts = [];
    let retained = 0;
    let last = 0, tick = Date.now();
    async function report(position) {
      if (Date.now() - tick > 60) {
        onProgress(position / file.size);
        await new Promise(resolve => setTimeout(resolve, 0));
        tick = Date.now();
      }
    }
    for (const e of entries) {
      check(e.start >= last);
      let cue;
      if (effects) {
        const match = /^data\/sound\/(.+)\.ogg$/.exec(e.name);
        if (!match || !knownEffect(match[1], scope)) {
          // Skip unrelated payloads entirely, including mod/init.lua,
          // data/sound/*.lua, artwork, music and any unknown Ogg files.
          last = e.start + 30 + e.n + e.packed;
          continue;
        }
        cue = match[1];
        check(e.length >= 58 && e.length <= effectLimit && e.packed <= effectLimit + 1024 &&
          retained + e.length <= effectsLimit, '音效文件为空、过大或不完整。');
      }
      const header = view(effects ? await slice(e.start, e.start + 30 + e.n) : await range(e.start, 30 + e.n));
      check(header.getUint32(0, true) === 0x04034b50 && header.getUint16(6, true) === e.flags &&
        header.getUint16(8, true) === e.method && header.getUint16(26, true) === e.n);
      for (let i = 0; i < e.n; ++i) check(header.getUint8(30 + i) === index[e.pos + 46 + i]);
      if (!(e.flags & 8)) {
        check(header.getUint32(14, true) === e.crc && header.getUint32(18, true) === e.packed &&
          header.getUint32(22, true) === e.length);
      }
      const data = e.start + 30 + e.n + header.getUint16(28, true);
      last = data + e.packed;
      check(last <= offset);
      if (effects) {
        const content = await verify(await slice(data, last), e, e.length);
        checkEffect(content, cue);
        clips.push({cue, start:retained, length:e.length, crc:e.crc});
        parts.push(content);
        retained += content.length;
        await report(last);
        continue;
      }
      const init = type === 'addon' ? e.name === 'init.lua' : type === 'dlc' &&
        e.name !== 'boot-screen/init.lua' && /^[^/]*-[^/]+\/init\.lua$/.test(e.name);
      if (init) check(e.length > 0 && e.length <= 256 * 1024 && modules.length < 128, '扩展说明文件为空、过大或数量过多。');
      const large = Math.max(e.packed, e.length) > windowBytes;
      const music = type === 'music' && /\.ogg$/i.test(e.name);
      const source = await verify(large ? file.slice(data, last) : await range(data, e.packed), e,
        init ? e.length : music ? 320 : 0,
        large ? ratio => report(data + ratio * e.packed) : null);
      if (music) {
        const name = e.name.slice('data/music/'.length);
        checkTrack(source, name);
        tracks.push({name, start:data, packed:e.packed, length:e.length, method:e.method});
      }
      if (init) {
        const info = manifest(source);
        check(info && validId(info.id) && ['tome', 'boot'].includes(info.module),
          e.name + ' 缺少有效的 ToME 模块信息，请检查插件版本。');
        check(info.game[0] === 1 && info.game[1] <= (info.module === 'boot' ? 0 : 7),
          info.name + ' 需要其他游戏版本（' + info.game.join('.') + '）。');
        const folder = type === 'dlc' ? e.name.split('/')[0] : '';
        if (folder) check(validId(folder), '扩展模块目录名称不正确。');
        check(!modules.some(m => m.module === info.module && m.id === info.id), '包内有重复模块。');
        modules.push(info);
      }
      await report(last);
    }
    const meta = {type, modules, fileName:file.name, enabled:true, installed:Date.now()};
    if (effects) {
      check(clips.length, engine ? '引擎包内没有原版按钮音效。' :
        '游戏本体中没有找到支持的音效。请选择原版 tome.team 或 tome-1.7.6.team。');
      // Rebuild from exact byte arrays. A slice alone can keep the entire
      // original file alive in IndexedDB, including code we do not need.
      return {item:{...meta, key:'sfx:' + scope, module:scope, id:'sfx',
        name:engine ? '原版按钮音效' : '原版游戏音效', version:sourceName[1] || '',
        bytes:retained, clips}, file:new Blob(parts)};
    }
    meta.bytes = file.size;
    meta.tailCRC = crc32(new Uint8Array(tail.buffer));
    if (type === 'gfx') return {file, item:{...meta, key:'gfx:tome', module:'tome', id:'gfx',
      name:'原版图形包', version:gfxVersion}};
    if (type === 'music') return {file, item:{...meta, key:'music:tome', module:'tome', id:'music',
      name:'原版音乐包', version:musicVersion, tracks}};
    const primary = modules.find(m => m.module === 'tome') || modules[0];
    check(primary && (type !== 'dlc' || primary.module === 'tome'), type === 'dlc' ?
      '没有找到 DLC 的 ToME 子模块。请选择原始 .teaac 文件。' : '插件根目录缺少 init.lua。请选择原始 .teaa 文件。');
    return {file, item:{...meta, key:type + ':' + primary.module + ':' + primary.id, id:primary.id,
      name:primary.name, version:primary.version, module:primary.module}};
  }

  async function inspect(...args) {
    return (await prepare(...args)).item;
  }

  function validId(id) {
    return typeof id === 'string' && /^[\p{L}\p{N}_][\p{L}\p{N}_.+-]*$/u.test(id) &&
      new TextEncoder().encode(id).length <= 180;
  }

  function mountPath(item) {
    check(validId(item.id) && ['boot','tome'].includes(item.module), '本地扩展记录无效。');
    // Local audio has no PhysFS mount or Lua modules.
    if (item.type === 'music' || item.type === 'sfx') return null;
    if (item.type === 'gfx') return '/game/tome-gfx.team';
    if (item.type === 'dlc') return '/game/dlcs/' + item.id + '.teaac';
    check(item.type === 'addon', '扩展类型无效。');
    return '/game/addons/' + item.module + '-' + item.id + '.teaa';
  }

  function checkTrackIndex(item) {
    const error = '音乐包目录无效，请重新导入。';
    check(item.key === 'music:tome' && item.module === 'tome' && item.id === 'music' &&
      !item.modules.length && Array.isArray(item.tracks) && item.tracks.length, error);
    let last = 0;
    const names = new Set();
    for (const {name, start, packed, length, method} of item.tracks) {
      check(typeof name === 'string' && /\.ogg$/i.test(name) &&
        !/[\u0000-\u001f\\:|]/.test(name) && !name.split('/').some(p => !p || p === '.' || p === '..') &&
        !names.has(name) && [start, packed, length].every(Number.isSafeInteger) &&
        start >= last && packed > 0 && start + packed <= item.bytes && length >= 58 && length < 2 * GiB &&
        (method === 8 || (method === 0 && packed === length)), error);
      names.add(name);
      last = start + packed;
    }
  }

  function checkEffectIndex(item) {
    const error = '音效目录无效，请重新导入。';
    check(item.key === 'sfx:' + item.module && item.id === 'sfx' && !item.modules.length &&
      Array.isArray(item.clips) && item.clips.length && item.bytes <= effectsLimit, error);
    const seen = new Set();
    let offset = 0;
    for (const {cue, start, length, crc} of item.clips) {
      check(knownEffect(cue, item.module) && !seen.has(cue) && start === offset &&
        Number.isSafeInteger(length) && length >= 58 && length <= effectLimit &&
        Number.isSafeInteger(crc) && (crc >>> 0) === crc, error);
      seen.add(cue);
      offset += length;
    }
    check(offset === item.bytes, error);
  }

  function validate(items) {
    let bytes = 0;
    const ids = new Set(), paths = new Set();
    for (const item of items) {
      const path = mountPath(item) ?? item.key;
      if (item.type === 'music') checkTrackIndex(item);
      if (item.type === 'sfx') checkEffectIndex(item);
      check(!paths.has(path), '文件名冲突，请先移除旧的扩展包。');
      paths.add(path);
      for (const m of item.modules) {
        const id = m.module + ':' + m.id;
        check(!ids.has(id), '重复模块 ' + m.id + '，请先移除冲突的扩展。');
        ids.add(id);
      }
      check(Number.isSafeInteger(item.bytes) && item.bytes >= 22, '本地扩展大小无效。');
      if (item.enabled) bytes += item.bytes;
    }
    check(bytes <= enabledLimit, '同时启用的扩展合计不能超过 2 GiB。请先停用部分扩展。');
  }

  function plan(current, incoming) {
    const next = new Map(current.map(item => [item.key, item]));
    const replace = [], batch = new Set();
    for (const item of incoming) {
      check(!batch.has(item.key), '同一批有重复的扩展 ' + item.name + '，请只选择一个版本。');
      batch.add(item.key);
      if (next.has(item.key)) replace.push(next.get(item.key));
      next.set(item.key, item);
    }
    validate([...next.values()]);
    return replace;
  }

  // PhysFS reads ZIPs synchronously on the main thread, where FileReaderSync
  // isn't available. A blob: URL addresses only this local slice. Use a
  // sentinel to prevent BOM detection, then recover the low byte of each
  // x-user-defined character (synchronous window XHR cannot use arraybuffer).
  function readSlice(file, start, end) {
    const url = URL.createObjectURL(new Blob(['.', file.slice(start, end)], {type:'application/octet-stream'}));
    try {
      const req = new XMLHttpRequest();
      req.open('GET', url, false);
      req.overrideMimeType('text/plain; charset=x-user-defined');
      req.send();
      const body = req.responseText;
      check(req.status === 200 && body.length === end - start + 1 && body[0] === '.');
      const bytes = new Uint8Array(end - start);
      for (let i = 0; i < bytes.length; ++i) bytes[i] = body.charCodeAt(i + 1);
      return bytes;
    } finally {
      URL.revokeObjectURL(url);
    }
  }

  // Keep MEMFS's stat and seek semantics. Share one bounded, least-recently
  // used cache between all large packages, including their ZIP directories.
  function mountPaged(fs, file, path, pages) {
    const pageSize = 128 * 1024;
    function page(at) {
      const key = path + ':' + at;
      let data = pages.get(key);
      if (data) pages.delete(key);
      else {
        data = readSlice(file, at, Math.min(at + pageSize, file.size));
        if (pages.size >= 24 * MiB / pageSize) pages.delete(pages.keys().next().value);
      }
      pages.set(key, data);
      return data;
    }

    // Detect unavailable local blob reads while the store can still roll back.
    try { page(0); }
    catch { throw new Error('当前浏览器无法按需读取大型扩展。请检查本地存储或停用该文件。'); }
    const node = fs.create(path, 0o444);
    node.usedBytes = file.size;
    node.stream_ops = {
      llseek:node.stream_ops.llseek,
      read(stream, buffer, offset, length, position) {
        let copied = 0;
        while (copied < length && position < file.size) {
          const skip = position % pageSize;
          let bytes;
          try { bytes = page(position - skip); }
          catch { throw new fs.ErrnoError(29); } // WASI EIO
          const count = Math.min(bytes.length - skip, length - copied);
          buffer.set(bytes.subarray(skip, skip + count), offset + copied);
          position += count;
          copied += count;
        }
        return copied;
      }
    };
  }

  // Keep the preference outside the package list. Older releases must never
  // see a synthetic package, and the built-in files stay out of user storage.
  const translationKey = 'builtin:tome:chn-mod';
  class Store {
    constructor(name = 'te4-1.7.6-addons') {
      this.name = name;
    }

    async open() {
      if (!this.db) this.db = new Promise((resolve, reject) => {
        const req = indexedDB.open(this.name, 1);
        req.onupgradeneeded = () => {
          req.result.createObjectStore('packages', {keyPath:'key'});
          req.result.createObjectStore('files');
        };
        req.onsuccess = () => {
          const db = req.result;
          db.onversionchange = () => { db.close(); this.db = null; };
          db.onclose = () => { this.db = null; };
          resolve(db);
        };
        req.onerror = () => reject(req.error);
      }).catch(error => { this.db = null; throw error; });
      return this.db;
    }

    async transaction(mode, operation) {
      const db = await this.open();
      return new Promise((resolve, reject) => {
        const tx = db.transaction(['packages', 'files'], mode);
        let result, failure;
        tx.oncomplete = () => resolve(result?.result);
        tx.onabort = () => reject(failure || tx.error || new Error('本地扩展操作未完成。'));
        const abort = error => { failure = error; tx.abort(); };
        try {
          result = operation(tx.objectStore('packages'), tx.objectStore('files'), abort);
        } catch (error) {
          abort(error);
        }
      });
    }

    list() {
      return this.transaction('readonly', packages => packages.getAll());
    }

    async translationEnabled() {
      return await this.read(translationKey) !== false;
    }

    read(key) {
      return this.transaction('readonly', (_, files) => files.get(key));
    }

    // Some ephemeral WebKit stores accept ordinary records but reject Blobs,
    // and can stall a multi-file transaction. Isolate the probe: writing and
    // deleting a Blob in the same transaction can leave WebKit with a stale
    // backing file for the next package.
    async checkFiles() {
      if (this.filesReady) return;
      const probe = new Store(this.name + '-probe');
      let db;
      try {
        db = await probe.open();
        await probe.transaction('readwrite', (_, files) => files.put(new Blob(['x']), 0));
        this.filesReady = true;
      } catch (error) {
        if (error.name === 'QuotaExceededError') throw error;
        throw new Error('当前浏览器无法保存扩展文件。请使用普通窗口，并允许网站存储数据。');
      } finally {
        db?.close();
        indexedDB.deleteDatabase(probe.name);
      }
    }

    // Compare the snapshot again inside the transaction for browsers without
    // Web Locks. A cancelled replacement or quota failure keeps every old blob.
    change(snapshot, changes, translationEnabled) {
      return this.transaction('readwrite', (packages, files, abort) => {
        const req = packages.getAll();
        req.onsuccess = () => {
          try {
            check(JSON.stringify(snapshot) === JSON.stringify(req.result), '其他窗口更改了扩展，请刷新网页后再试。');
            const next = new Map(req.result.map(item => [item.key, item]));
            for (const {item, file, remove} of changes) {
              if (remove) {
                packages.delete(item.key);
                files.delete(item.key);
                next.delete(item.key);
              } else {
                check(next.has(item.key) || file, '扩展包不存在。');
                if (file) {
                  check(file.size === item.bytes, '扩展文件大小与目录不符。');
                  files.put(file.slice(0, file.size), item.key);
                }
                packages.put(item);
                next.set(item.key, item);
              }
            }
            validate([...next.values()]);
            // Commit "disable all" together with the local package changes.
            if (translationEnabled !== undefined) files.put(translationEnabled, translationKey);
          } catch (error) {
            abort(error);
          }
        };
      });
    }

    async mount(fs, items, progress) {
      validate(items.filter(item => item.enabled));
      const mounted = [], pages = new Map(), effects = new Map();
      let direct = 16 * MiB, music = null;
      try {
        for (const item of items) {
          if (!item.enabled) continue;
          progress(item);
          if (item.type === 'sfx') {
            // Losing an optional clip must not unmount add-ons needed by a save.
            const file = await this.read(item.key).catch(() => null);
            if (file && file.size === item.bytes) {
              for (const {cue, start, length, crc} of item.clips) {
                effects.set(cue, async () => {
                  const bytes = new Uint8Array(await file.slice(start, start + length).arrayBuffer());
                  check(bytes.length === length && crc32(bytes) === crc, '本地音效校验失败。');
                  checkEffect(bytes, cue);
                  return bytes;
                });
              }
            }
            continue;
          }
          const file = await this.read(item.key);
          check(file && file.size === item.bytes, '找不到完整的 ' + item.name + '，请重新导入。');
          if (item.tailCRC !== undefined) {
            const tail = new Uint8Array(await file.slice(-tailBytes).arrayBuffer());
            check(tail.length === Math.min(tailBytes, item.bytes) && crc32(tail) === item.tailCRC,
              item.name + ' 与导入时的文件不符，请重新导入。');
          }
          if (item.type === 'music') {
            music = {file, tracks:new Map(item.tracks.map(track => [track.name, track]))};
            continue;
          }
          const path = mountPath(item);
          check(!fs.analyzePath(path).exists, '扩展与已有游戏文件重名。');
          mounted.push(path);
          if (file.size <= direct) {
            const data = new Uint8Array(await file.arrayBuffer());
            check(data.length === item.bytes);
            fs.writeFile(path, data, {canOwn:true});
            direct -= data.length;
          } else {
            mountPaged(fs, file, path, pages);
          }
        }
        return {music, effects};
      } catch (error) {
        for (const path of mounted) {
          if (fs.analyzePath(path).exists) fs.unlink(path);
        }
        throw error;
      }
    }
  }

  return {Store, kind, checkSelection, inspect, prepare, plan, validate, mountPath, size};
})();

if (typeof module !== 'undefined') module.exports = WebAddons;
