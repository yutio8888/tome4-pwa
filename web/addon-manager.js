'use strict';

class WebAddonManager {
  constructor(state) {
    this.state = state;
    this.store = new WebAddons.Store();
    this.dialog = byId('addon-manager');
    this.installed = [];
    this.translationEnabled = true;
    this.translationMounted = false;
    this.effects = new Map();
    this.started = new Map();
    this.loaded = new Map();
    this.selected = [];
    this.bootKey = 'te4-1.7.6-loading-addons';
    this.safe = params.get('safe') === '1';
    this.ready = this.busy = this.marked = false;

    byId('addons').onclick = () => this.open();
    // Mobile file providers can hide unknown extensions when asked to filter
    // by MIME type. The same name, size and archive checks run on all devices.
    if (touch) byId('addon-picker').removeAttribute('accept');
    byId('addon-select').onclick = () => byId('addon-picker').click();
    byId('addon-picker').onchange = event => {
      const files = Array.from(event.target.files);
      event.target.value = '';
      if (files.length && this.editable && !this.busy) this.select(files);
    };
    byId('addon-cancel').onclick = () => this.select([]);
    byId('addon-confirm').onclick = () => this.run(() => this.install());
    byId('translation-toggle').onclick = () => {
      if (this.localTranslation) return;
      this.run(() => this.commit([], this.translationEnabled ? '已停用汉化补充。' : '已启用汉化补充。',
        undefined, !this.translationEnabled));
    };
    byId('addon-disable').onclick = () => {
      if (confirm('停用全部扩展？文件会保留，依赖它们的角色暂时不能继续。')) {
        this.run(() => this.commit(this.installed.filter(item => item.enabled)
          .map(item => ({item:{...item, enabled:false}})), '已全部停用。', undefined, false));
      }
    };
    byId('addon-restart').onclick = () => this.restart(this.marked);
    byId('safe-start').onclick = () => this.restart(true);
    this.dialog.addEventListener('cancel', e => { if (this.busy) e.preventDefault(); });
    this.dialog.addEventListener('close', () => { this.selected = []; });
    window.addEventListener('beforeunload', event => {
      if (this.busy) { event.preventDefault(); event.returnValue = ''; }
    });
  }

  get editable() {
    const {menu, recovery, transfer} = this.state();
    return this.ready && (menu || recovery) && !transfer;
  }

  restart(safe) {
    if (this.busy || this.state().pending) return;
    const url = new URL(location.href);
    if (safe) url.searchParams.set('safe', '1');
    else url.searchParams.delete('safe');
    if (location.href === url.href) location.reload();
    else location.replace(url);
  }

  // Only set the marker when a package will actually be loaded. If startup
  // cannot reach the menu, the next launch can still open the manager.
  guard(value) {
    try {
      if (value) localStorage.setItem(this.bootKey, '1');
      else localStorage.removeItem(this.bootKey);
    } catch { /* ?safe=1 also works when localStorage is unavailable. */ }
    this.marked = value;
  }

  // An imported module, including one in a collection, owns its ID even
  // when disabled. Only removing it restores the built-in preference.
  get localTranslation() {
    return this.installed.find(item =>
      item.modules.some(m => m.module === 'tome' && m.id === 'chn-mod'));
  }

  get useTranslation() {
    return !!this.translationVersion && this.translationEnabled && !this.localTranslation;
  }

  async mount(fs, progress) {
    try { this.safe ||= localStorage.getItem(this.bootKey) === '1'; } catch {}
    try {
      [this.installed, this.translationEnabled] = await Promise.all([
        this.store.list(), this.store.translationEnabled()
      ]);
      if (!this.safe && this.installed.some(item => item.enabled)) {
        this.guard(true);
        const media = await this.store.mount(fs, this.installed, progress);
        this.music = media.music;
        this.effects = media.effects;
        for (const item of this.installed) {
          if (item.enabled && item.type === 'sfx' && !this.effects.has(item.clips[0].cue)) {
            this.failure = item.name + '文件不可用，已使用合成音效。可重新导入。';
          }
          if (item.enabled) this.started.set(item.key, item.installed);
        }
      }
    } catch (error) {
      console.warn('Local add-ons unavailable', error);
      this.failure = '无法读取本地扩展。' + error.message;
      // The base game can still start when optional storage is unavailable.
      if (this.marked) this.safe = true;
    }
    // Only the chosen source enters the engine's discovery path. The usual
    // game-version, config and per-character save filters still apply.
    if (!this.safe && this.useTranslation) {
      fs.rename('/bundled/tome-chn-mod', '/game/addons/tome-chn-mod');
      this.translationMounted = true;
    }
    this.ready = true;
  }

  get changed() {
    const enabled = this.installed.filter(item => item.enabled);
    return this.useTranslation !== this.translationMounted || this.started.size !== enabled.length ||
      enabled.some(item => this.started.get(item.key) !== item.installed);
  }

  controls() {
    const {menu, pending, recovery, transfer} = this.state();
    if (this.ready && menu && !this.reachedMenu && this.loaded.has('boot')) {
      this.reachedMenu = true;
      if (this.marked || this.safe) this.guard(false);
      if (this.safe) queueMicrotask(() => {
        if (!document.querySelector('dialog[open]')) this.open();
      });
    }
    byId('safe-start').hidden = !recovery || !(this.marked || this.started.size || this.translationMounted);
    byId('safe-start').disabled = pending;
    byId('addons').disabled = !this.ready || transfer;
    if (!this.dialog.open) return;
    const locked = !this.editable;
    byId('addon-locked').hidden = !locked;
    byId('addon-select').disabled = locked || this.busy;
    byId('addon-confirm').disabled = locked || this.busy;
    byId('translation-toggle').disabled = locked || this.busy;
    byId('addon-disable').disabled = locked || this.busy;
    byId('addon-restart').disabled = locked || pending || this.busy;
    byId('addon-cancel').disabled = this.busy;
    this.dialog.querySelector('.close').disabled = this.busy;
    for (const button of byId('addon-list').querySelectorAll('button')) button.disabled = locked || this.busy;
  }

  open() {
    if (!this.ready || this.dialog.open) return;
    this.selected = [];
    try { this.required = Characters.addonIds(Module.FS); }
    catch { this.required = new Set(); }
    this.dialog.showModal();
    this.render();
    const warning = this.failure || (this.marked ? '启动未完成。可以先跳过所有扩展，再停用有问题的包。' : '');
    this.report(warning, !!warning);
    byId('addon-body').scrollTop = 0;
  }

  report(text, error = false) {
    const changed = this.changed;
    const restart = this.safe || changed || this.marked;
    byId('addons').classList.toggle('changed', restart);
    byId('addon-restart').hidden = !restart || this.busy || !!this.selected.length;
    byId('addon-restart').textContent = this.safe ? '正常启动' : this.marked ? '跳过扩展启动' : '重启游戏';
    const result = byId('addon-result');
    result.classList.toggle('error', error);
    result.textContent = text || (changed && !this.safe ? '更改已保存，重启游戏后生效。' : '');
    byId('addon-bottom').hidden = !result.textContent && byId('addon-restart').hidden;
  }

  select(files) {
    try {
      WebAddons.checkSelection(files);
      this.selected = files;
      this.render();
      this.report('');
      byId('addon-body').scrollTop = 0;
      if (files.length) byId('addon-confirm').focus({preventScroll:true});
    } catch (error) { this.report(error.message, true); }
  }

  async run(action) {
    if (!this.editable || this.busy) return;
    this.busy = true;
    this.controls();
    let text, failed = false;
    try {
      text = await action();
    } catch (error) {
      failed = true;
      text = error.name === 'QuotaExceededError' ? '空间不足，原有扩展未改变。请释放空间后再试。' :
        '操作失败。' + error.message;
    } finally {
      this.busy = false;
      this.selected = [];
      this.render();
      this.report(text, failed);
    }
  }

  async install() {
    this.report('正在检查本地存储…');
    await this.store.checkFiles();
    const batch = [];
    for (const file of this.selected) {
      const progress = ratio => this.report('正在校验 ' + file.name + ' · ' + Math.floor(ratio * 100) + '%');
      progress(0);
      try {
        batch.push(await WebAddons.prepare(file, undefined, progress));
      } catch (error) { throw new Error(file.name + ' · ' + error.message); }
    }
    const replace = WebAddons.plan(this.installed, batch.map(entry => entry.item));
    if (replace.length && !confirm('已安装以下扩展，替换后会启用新文件。确定继续吗？\n' +
        replace.map(item => item.name + ' ' + item.version).join('\n'))) return '已取消，原有扩展未改变。';
    const count = batch.reduce((sum, {item}) => sum + (item.clips?.length || 0), 0);
    return this.commit(batch, '已导入 ' + batch.length + ' 个扩展。' +
      (count ? '已提取 ' + count + ' 个音效。' : ''), count ? '重启后点「音效」开启。' : undefined);
  }

  async commit(batch, message, restartHint = '重启游戏后生效。', translationEnabled) {
    if (!this.editable) throw new Error('请先回到主菜单。');
    this.report('正在写入本地扩展…');
    await this.store.change(this.installed, batch, translationEnabled);
    if (translationEnabled !== undefined) this.translationEnabled = translationEnabled;
    this.installed = await this.store.list();
    this.failure = null;
    return message + (this.changed ? restartHint : '');
  }

  render() {
    const make = (tag, text, className = '') => {
      const node = document.createElement(tag);
      node.textContent = text;
      node.className = className;
      return node;
    };
    const rows = this.installed;
    const enabled = rows.filter(item => item.enabled);
    const ids = new Set(enabled.flatMap(item => item.modules.map(m => m.module + ':' + m.id)));
    const total = rows.reduce((n, item) => n + item.bytes, 0);
    const used = enabled.reduce((n, item) => n + item.bytes, 0);
    const reviewing = this.selected.length > 0;
    const {menu} = this.state();
    if (this.useTranslation) ids.add('tome:chn-mod');
    const missing = [], disabled = new Set();
    for (const id of this.required) {
      if (ids.has('tome:' + id)) continue;
      const item = rows.find(row => row.modules.some(m => m.module === 'tome' && m.id === id));
      if (item) disabled.add(item.name);
      else if (id === 'chn-mod' && this.translationVersion) disabled.add('内置汉化补充');
      else missing.push(id);
    }
    const message = byId('addon-required');
    message.hidden = reviewing || !(disabled.size || missing.length);
    message.textContent = '部分角色需要以下扩展才能继续。' +
      (disabled.size ? '请启用 ' + [...disabled].join('、') + '。' : '') +
      (missing.length ? '请重新导入 ' + missing.join('、') + '。' : '');
    byId('addon-count').textContent = rows.length ? '本地已启用 ' + enabled.length + ' / ' + rows.length : '尚未导入本地扩展';
    byId('addon-size').textContent = WebAddons.size(used) + ' / 2 GiB' +
      (used < total ? ' · 本地共 ' + WebAddons.size(total) : '');
    byId('addon-safe').hidden = !this.safe;
    byId('addon-actions').hidden = reviewing;
    byId('addon-review').hidden = !reviewing;
    const sources = this.selected.filter(file => WebAddons.kind(file) === 'sfx');
    const onlySounds = reviewing && sources.length === this.selected.length;
    byId('addon-extract').hidden = !sources.length;
    byId('addon-trust').hidden = onlySounds;
    byId('addon-confirm').textContent = onlySounds ? '提取并启用音效' : '导入并启用';
    byId('addon-disable').hidden = reviewing || !(enabled.length || this.useTranslation) || !this.editable;
    byId('translation').hidden = reviewing || !this.translationVersion;
    const local = this.localTranslation;
    const status = local ? (local.enabled ? '本地版优先' : '本地版已停用') : !this.translationEnabled ? '已停用' :
      this.safe ? '已跳过' : !this.translationMounted ? '待重启' :
      !menu && this.loaded.has('tome') ? (this.loaded.get('tome').has('chn-mod') ? '已加载' : '本局未加载') : '已启用';
    const translationState = byId('translation-state');
    translationState.textContent = 'v' + this.translationVersion + ' · ' + status;
    translationState.classList.toggle('addon-enabled', this.useTranslation && !this.safe);
    byId('translation-note').textContent = local ?
      '移除本地 chn-mod 后可使用内置版。' : '新角色可用，已有角色沿用原插件清单。';
    const toggle = byId('translation-toggle');
    toggle.hidden = !!local;
    toggle.textContent = this.translationEnabled ? '停用' : '启用';
    toggle.className = this.translationEnabled ? 'secondary' : '';
    toggle.setAttribute('aria-label', toggle.textContent + ' 内置汉化补充');
    byId('addon-selection').replaceChildren(...this.selected.map(file => {
      const li = make('li', file.name);
      li.append(make('small', WebAddons.size(file.size)));
      return li;
    }));
    byId('addon-list').hidden = reviewing;
    byId('addon-list').replaceChildren(...rows.map(item => {
      const row = document.createElement('li');
      const info = make('div', '', 'addon-details');
      const primary = make('div', '');
      const gfx = item.type === 'gfx', music = item.type === 'music', sfx = item.type === 'sfx';
      primary.append(make('span', sfx ? '音效' : music ? '音乐' : gfx ? 'GFX' : item.type === 'dlc' ? 'DLC' : '插件',
        'addon-type ' + item.type), item.name);
      primary.title = item.fileName;
      const sub = make('div', '', 'addon-detail');
      const active = this.started.get(item.key) === item.installed;
      const loaded = this.loaded.get(item.module)?.has(item.id);
      const state = !item.enabled ? '已停用' : this.safe ? '已跳过' : !active ? '待重启' :
        item.key === 'sfx:boot' ? '按钮已静音' :
        sfx && !this.effects.has(item.clips[0].cue) ? '已改用合成音效' :
        !menu && item.module === 'tome' && this.loaded.has('tome') ?
          (music || sfx ? '已启用' : gfx ? '已挂载' : loaded ? '已加载' : '本局未加载') : '已启用';
      sub.append(make('span', state, item.enabled && !this.safe ? 'addon-enabled' : ''),
        item.version ? ' · v' + item.version : '', music ? ' · ' + (item.tracks?.length || 0) + ' 首' : '',
        sfx ? ' · ' + item.clips.length + ' 个音效' : '',
        ' · ' + WebAddons.size(item.bytes));
      info.append(primary, sub);
      if (item.enabled) {
        const missing = item.modules.flatMap(m => m.requires.filter(id => !ids.has(m.module + ':' + id)));
        if (missing.length) info.append(make('div', '缺少依赖 ' + missing.join('、'), 'addon-warning'));
      }
      const buttons = make('div', '', 'addon-buttons');
      const toggle = make('button', item.enabled ? '停用' : '启用', item.enabled ? 'secondary' : '');
      toggle.setAttribute('aria-label', toggle.textContent + ' ' + item.name);
      toggle.onclick = () => this.run(() => this.commit([{item:{...item, enabled:!item.enabled}}],
        item.enabled ? '已停用。' : '已启用。'));
      const remove = make('button', '移除', 'remove');
      remove.setAttribute('aria-label', '移除 ' + item.name);
      remove.onclick = () => {
        if (confirm(local === item && item.type === 'addon' && this.translationEnabled ?
            '移除本地汉化补充？重启后将改用内置版，角色会保留。' :
            item.key === 'sfx:boot' ? '移除“' + item.name + '”？按钮仍会保持静音。' :
            sfx ? '移除“' + item.name + '”？重启后对应声音恢复为合成音效，音乐和角色不受影响。' :
            music ? '移除本地音乐包？重启后不再播放背景音乐，音效和角色不受影响。' :
            gfx ? '移除原版图形包？重启后将使用 Open Art，角色不受影响。' :
            '移除“' + item.name + '”的本地扩展文件？角色不会被删除，依赖它的存档需要重新导入扩展才能继续。'))
          this.run(() => this.commit([{item, remove:true}], '已移除本地扩展文件。'));
      };
      buttons.append(toggle, remove);
      row.append(info, buttons);
      return row;
    }));
    this.controls();
  }
}
