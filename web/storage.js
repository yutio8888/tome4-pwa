'use strict';

/* One writer per browser profile. MEMFS is the working copy, IndexedDB only
 * receives a batch after SavefilePipe has checked the finished archives. */
class LocalSaves {
  constructor(update) {
    this.update = update;
    this.busy = false;
    this.writingCharacter = false;
    this.dirty = false;
    this.saving = false;
    this.character = false;
    this.failure = null;
    this.aborted = false;
    this.lastSave = null;
    this.timer = null;
    this.deferred = new Error('The local save batch changed during the IndexedDB read');
  }

  get pending() {
    return this.saving || this.dirty || this.busy;
  }

  async open(module) {
    if (navigator.locks) {
      await new Promise((resolve, reject) => {
        navigator.locks.request('te4-home', {ifAvailable:true}, lock => {
          if (!lock) throw new Error('另一个标签页正在使用本地存档。请先关闭它，再刷新此页。');
          resolve();
          // The browser releases this lock when the document goes away.
          return new Promise(() => {});
        }).catch(reject);
      });
    }

    const {FS, IDBFS} = module;
    if (!globalThis.indexedDB || typeof IDBFS.queuePersist !== 'function' || typeof IDBFS.reconcile !== 'function') {
      throw new Error('无法使用本地存档。请允许此网站使用 IndexedDB。');
    }
    module.ENV.HOME = '/user';
    FS.mkdir('/user');
    // Keep IDBFS's write/rename/unlink tracking, but own the queue. Its
    // default timer can persist a partially written .tmp between game ticks
    // and does not propagate a quota failure to the application.
    let restoring = true;
    IDBFS.queuePersist = () => {
      if (!restoring) this.changed();
    };
    this.guardWrites(IDBFS);
    FS.mount(IDBFS, {autoPersist:true}, '/user');
    this.sync = (populate, callback) => FS.syncfs(populate, callback);
    try {
      await new Promise((resolve, reject) => this.sync(true, err => err ? reject(err) : resolve()));
    } catch (error) {
      console.error('Unable to restore local profile', error);
      throw new Error('无法读取浏览器存档。请检查站点的存储权限，保留原数据后重试。');
    }
    restoring = false;
    FS.mkdirTree('/user/.t-engine/4.0/settings');
    window.addEventListener('beforeunload', event => {
      if (this.pending) {
        event.preventDefault();
        event.returnValue = true;
      }
    });
    document.addEventListener('visibilitychange', () => {
      if (document.hidden) this.flush();
    });
    this.update(this);
  }

  guardWrites(idb) {
    // IDBFS lists local paths, asynchronously reads the remote directory,
    // then opens the listed local files. A new save can replace those files
    // in between. Reschedule the entire batch before it starts a transaction.
    const reconcile = idb.reconcile;
    idb.reconcile = (src, dst, done) => {
      if (src.type === 'local' && (this.aborted || this.saving || this.dirty))
        return done(this.deferred);
      return reconcile(src, dst, done);
    };
  }

  changed() {
    if (this.aborted) return;
    this.dirty = true;
    if (!this.busy && !this.saving && !this.timer && !this.failure) {
      this.timer = setTimeout(() => this.flush(), 80);
    }
  }

  gameState(saving, character) {
    if (this.aborted) return;
    this.saving = Boolean(saving);
    this.character ||= Boolean(character);
    if (!saving) {
      this.dirty = true;
      this.flush();
    }
    this.update(this);
  }

  // A failed game archive may have already replaced files in MEMFS. It
  // cannot be retried as a storage transaction. Keep the last good IDB copy.
  abort() {
    this.aborted = true;
    clearTimeout(this.timer);
    this.timer = null;
    this.dirty = this.saving = this.character = false;
  }

  flush() {
    clearTimeout(this.timer);
    this.timer = null;
    if (this.aborted || this.saving || this.busy || !this.dirty) return;
    const character = this.character;
    this.writingCharacter = character;
    this.character = this.dirty = false;
    this.busy = true;
    this.failure = null;
    this.update(this);
    const done = error => {
      this.busy = false;
      this.writingCharacter = false;
      if (this.aborted) return;
      if (error === this.deferred) {
        this.character ||= character;
        this.dirty = true;
        this.flush();
      } else if (error) {
        console.error('Local save failed', error);
        this.failure = error;
        this.character ||= character;
        this.dirty = true;
      } else {
        if (character) this.lastSave = new Date();
        if (this.dirty) this.flush();
      }
      this.update(this);
    };
    try {
      this.sync(false, done);
    } catch (error) {
      done(error);
    }
  }
}

if (typeof module !== 'undefined') module.exports = {LocalSaves};
