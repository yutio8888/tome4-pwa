'use strict';

// Browser persistence covers this entire origin, including IndexedDB and
// offline files. Only request it from the player's explicit button press.
async function protectionStatus(storage, request = false) {
  if (!storage || typeof storage.persisted !== 'function') return 'unsupported';
  try {
    if (request) return await storage.persist() ? 'protected' : 'denied';
    if (await storage.persisted()) return 'protected';
    return typeof storage.persist === 'function' ? 'available' : 'unsupported';
  } catch {
    return 'unsupported';
  }
}

// These are independent of the engine's IDBFS database. Backups are optional:
// a quota error here must never invalidate an already committed campaign.
// Read just the metadata to populate the dialog, even with large campaigns.
class SaveHistory {
  constructor() {
    this.db = null;
  }

  open() {
    if (!this.db) {
      this.db = new Promise((resolve, reject) => {
        const req = indexedDB.open('te4-1.7.6-character-history', 1);
        req.onupgradeneeded = () => {
          req.result.createObjectStore('entries', {keyPath:'id', autoIncrement:true});
          req.result.createObjectStore('files');
        };
        req.onsuccess = () => {
          const db = req.result;
          db.onversionchange = () => { db.close(); this.db = null; };
          db.onclose = () => { this.db = null; };
          resolve(db);
        };
        req.onerror = () => reject(req.error);
      }).catch(error => {
        this.db = null;
        throw error;
      });
    }
    return this.db;
  }

  async transaction(mode, run) {
    const db = await this.open();
    return new Promise((resolve, reject) => {
      const tx = db.transaction(['entries', 'files'], mode);
      let result;
      tx.oncomplete = () => resolve(result?.result);
      tx.onabort = () => reject(tx.error || new Error('备份事务未完成。'));
      try {
        result = run(tx.objectStore('entries'), tx.objectStore('files'));
      } catch (error) {
        tx.abort();
        reject(error);
      }
    });
  }

  list() {
    return this.transaction('readonly', entries => entries.getAll()).then(rows => rows.reverse());
  }

  async read(id) {
    const blob = await this.transaction('readonly', (_, files) => files.get(id));
    if (!blob) throw new Error('这份自动备份已过期，请重新打开存档列表。');
    return blob;
  }

  put(blob, saved, count) {
    return this.transaction('readwrite', (entries, files) => {
      // Commit both writes and rotation together. Order by the generated ID,
      // not wall time (several saves can have the same timestamp).
      const added = entries.add({saved, count, bytes:blob.size});
      added.onsuccess = () => files.add(blob, added.result);
      const keys = entries.getAllKeys();
      keys.onsuccess = () => {
        for (const id of keys.result.slice(0, -2)) {
          entries.delete(id);
          files.delete(id);
        }
      };
    });
  }

  clear() {
    return this.transaction('readwrite', (entries, files) => {
      entries.clear();
      files.clear();
    });
  }
}

// Capture only after the primary write succeeds and the files are stable.
// Characters.pack freezes the complete roster synchronously before awaiting
// compression. If saves overlap, coalesce to the latest completed one.
class AutoBackup {
  constructor(store, notify) {
    this.store = store;
    this.notify = notify;
    this.busy = false;
    this.error = '';
    this.seen = null;
  }

  async observe(state, fs) {
    if (this.busy || state.pending || state.aborted || state.failure ||
        !state.lastSave || state.lastSave === this.seen) return;
    this.seen = state.lastSave;
    this.busy = true;
    this.error = '';
    this.notify();
    try {
      const count = Characters.list(fs).length;
      if (count) {
        const data = await Characters.pack(fs, 32 * 1024 * 1024);
        await this.store.put(data, this.seen.getTime(), count);
      }
    } catch (error) {
      console.warn('Automatic backup', error);
      this.error = '自动备份未完成，请下载角色备份。';
    } finally {
      this.busy = false;
      this.notify();
    }
    if (state.lastSave !== this.seen) return this.observe(state, fs);
  }
}

if (typeof module !== 'undefined') module.exports = {protectionStatus, SaveHistory, AutoBackup};
