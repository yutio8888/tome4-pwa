'use strict';

/* The browser save archive contains complete character folders (including
 * visited levels). Never import configuration, account files or add-ons. */
const Characters = (() => {
  const home = '/user/.t-engine/4.0/tome/save';
  const format = 'ToME4-1.7.6/wasm32-lua51/v1';
  const limit = 256 * 1024 * 1024;
  const filename = /^(?!\.{1,2}$)[a-z0-9_.-]{1,255}$/i;
  const allowed = name => ['desc.lua','cur.png','last_log.txt','game.teag'].includes(name) ||
    /^(?:zone|level)-[a-zA-Z0-9_+.-]+\.tea[zl]$/.test(name);
  const isArchive = name => /\.tea[gzl]$/.test(name);
  const isZip = data => data.length >= 22 && data[0] === 80 && data[1] === 75 &&
    data[2] === 3 && data[3] === 4;

  function validFile(name, data) {
    if (isArchive(name)) return isZip(data);
    if (name === 'desc.lua') return new TextDecoder().decode(data.subarray(0,128))
      .startsWith('module = "tome"\nmodule_version = {1,7,6}\n');
    return true;
  }

  function list(fs) {
    if (!fs.analyzePath(home).exists) return [];
    return fs.readdir(home).filter(id => filename.test(id) &&
      fs.isDir(fs.stat(home + '/' + id).mode) &&
      fs.analyzePath(home + '/' + id + '/game.teag').exists &&
      fs.analyzePath(home + '/' + id + '/desc.lua').exists).sort();
  }

  // Savefile.lua writes one literal list on line three. Never run a save's
  // Lua code in the manager, even when the file came from an imported backup.
  function addonIds(fs) {
    const result = new Set();
    for (const id of list(fs)) {
      const path = home + '/' + id + '/desc.lua';
      if (fs.stat(path).size > 256 * 1024) continue;
      const desc = new TextDecoder().decode(fs.readFile(path));
      const line = desc.split('\n', 3)[2];
      const addons = /^addons = \{([^}]*)\}$/.exec(line);
      if (!addons || /^loadable = false$/m.test(desc)) continue;
      for (const match of addons[1].matchAll(/'([^']{1,180})'/g)) result.add(match[1]);
    }
    return result;
  }

  // Compress an immutable snapshot away from the game loop. A blob worker
  // also works from the offline HTML file and needs no network request.
  // The script is fixed. Character data only ever travels as a message.
  const gzipWorker = `
    self.onmessage = async ({data}) => {
      try {
        const stream = data.stream().pipeThrough(new CompressionStream('gzip'));
        self.postMessage(await new Response(stream).blob());
      } catch { self.postMessage(null); }
    };
    self.onmessageerror = () => self.postMessage(null);
  `;

  async function compress(input) {
    if (input.size > 128 * 1024 && typeof Worker === 'function') {
      let url, worker, timer;
      try {
        url = URL.createObjectURL(new Blob([gzipWorker], {type:'text/javascript'}));
        worker = new Worker(url);
        const archive = await new Promise(resolve => {
          worker.onmessage = e => resolve(e.data);
          worker.onmessageerror = () => resolve(null);
          worker.onerror = e => { e.preventDefault(); resolve(null); };
          // A discarded worker must not leave the backup manager busy.
          timer = setTimeout(() => resolve(null), 60000);
          worker.postMessage(input);
        });
        if (archive instanceof Blob && archive.size) return archive;
      } catch {
        // Some hosts block blob workers, or only support gzip on the page.
      } finally {
        clearTimeout(timer);
        worker?.terminate();
        if (url) URL.revokeObjectURL(url);
      }
    }

    // Keep the original stream boundaries even on fallback. Some gzip
    // implementations produce different bytes if given different chunks.
    return new Response(input.stream().pipeThrough(new CompressionStream('gzip'))).blob();
  }

  async function pack(fs, maxBytes = limit) {
    const files = [], parts = [];
    let size = 0;
    for (const id of list(fs)) {
      for (const name of fs.readdir(home + '/' + id).sort()) {
        if (!allowed(name)) continue;
        const path = home + '/' + id + '/' + name;
        // Bound the cost of automatic copies before allocating a large file.
        if (size + fs.stat(path).size > maxBytes && maxBytes < limit)
          throw new Error('存档超过自动备份上限，请手动下载角色备份。');
        const data = fs.readFile(path);
        if (!validFile(name, data)) throw new Error('存档不完整，请重新保存后再试。');
        size += data.length;
        if (size > limit) throw new Error('存档超过 256 MiB，无法一次打包。');
        files.push([id, name, data.length]);
        parts.push(data);
      }
    }
    if (!files.length) throw new Error('还没有角色存档。请先在游戏里保存。');
    const header = JSON.stringify({format, files}) + '\n';
    if (header.length > 1048576) throw new Error('备份文件数量过多。');
    return compress(new Blob([header, ...parts]));
  }

  async function unpack(blob) {
    const invalid = () => new Error('无法读取备份。请选择当前网页版导出的 .te4web 文件。');
    if (!blob.size || blob.size > limit + 1048576) throw invalid();
    const stream = blob.stream().pipeThrough(new DecompressionStream('gzip'));
    const reader = stream.getReader();
    const chunks = [];
    let total = 0;
    for (;;) {
      const {value, done} = await reader.read();
      if (done) break;
      total += value.length;
      if (total > limit + 1048576) {
        await reader.cancel();
        throw invalid();
      }
      chunks.push(value);
    }
    const bytes = new Uint8Array(await new Blob(chunks).arrayBuffer());
    const end = bytes.indexOf(10);
    if (end < 1 || end > 1048576) throw invalid();
    const index = JSON.parse(new TextDecoder().decode(bytes.subarray(0, end)));
    if (index.format !== format || !Array.isArray(index.files) || !index.files.length) throw invalid();
    const characters = new Map();
    let offset = end + 1;
    for (const entry of index.files) {
      if (!Array.isArray(entry) || entry.length !== 3) throw invalid();
      const [id, name, size] = entry;
      if (typeof id !== 'string' || !filename.test(id) ||
          typeof name !== 'string' || !allowed(name) || name.length > 255 ||
          !Number.isSafeInteger(size) || size < 0 || size > bytes.length - offset) throw invalid();
      if (!characters.has(id)) characters.set(id, new Map());
      const files = characters.get(id);
      if (files.has(name)) throw invalid();
      const data = bytes.subarray(offset, offset + size);
      if (!validFile(name, data)) throw invalid();
      files.set(name, data);
      offset += size;
    }
    if (offset !== bytes.length) throw invalid();
    for (const files of characters.values()) {
      if (!files.has('game.teag') || !files.get('desc.lua')?.length) throw invalid();
    }
    return characters;
  }

  function restore(fs, records) {
    // Keep all imported characters in one synchronous batch, before the
    // storage queue can run. Only directories created here may be undone.
    fs.mkdirTree(home);
    const staged = [];
    try {
      for (const [id, files] of records) {
        const target = home + '/' + id;
        if (fs.analyzePath(target).exists) continue;
        let temp;
        do {
          temp = '.import-' + crypto.getRandomValues(new Uint32Array(2)).join('-');
        } while (records.has(temp) || fs.analyzePath(home + '/' + temp).exists);
        const dir = home + '/' + temp;
        fs.mkdir(dir);
        staged.push({id, files, dir, target});
        for (const [name, data] of files) fs.writeFile(dir + '/' + name, data);
      }
      for (const item of staged) {
        fs.rename(item.dir, item.target);
        item.dir = item.target;
      }
      return staged.map(item => item.id);
    } catch (error) {
      for (const {files, dir} of staged) {
        for (const name of files.keys()) {
          if (fs.analyzePath(dir + '/' + name).exists) fs.unlink(dir + '/' + name);
        }
        fs.rmdir(dir);
      }
      throw error;
    }
  }

  return {list, addonIds, pack, unpack, restore};
})();

if (typeof module !== 'undefined') module.exports = Characters;
