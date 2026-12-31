'use strict';

// Give SDL a real drawing buffer at the requested density. The zoom is the
// ratio from Lua coordinates to buffer pixels, also used for fonts and input.
// Bound the two window textures, depth buffer and browser compositor on large
// monitors. Narrow windows retain a usable desktop layout and scale down.
function desktopSize(cssWidth, cssHeight, density, quality, ui, maxSide = 5120) {
  const aspect = Math.max(1024 / maxSide, Math.min(maxSide / 640, cssWidth / cssHeight));
  const roomW = Math.min(cssWidth, cssHeight * aspect);
  const roomH = Math.min(cssHeight, cssWidth / aspect);
  const min = Math.max(1024 / roomW, 640 / roomH);
  const max = Math.min(maxSide / roomW, maxSide / roomH,
    Math.sqrt(3840 * 2160 / (roomW * roomH)));
  const scale = Math.min(max, Math.max(min, density * quality / 100));
  let width = Math.max(1024, Math.round(roomW * scale));
  let height = Math.max(640, Math.round(roomH * scale));
  if (width * height > 3840 * 2160) {
    width = Math.max(1024, Math.floor(roomW * scale));
    height = Math.max(640, Math.floor(roomH * scale));
  }
  const zoom = Math.min(2.75, width / 1024, height / 640, Math.max(1, scale * ui / 100));
  return {width, height, zoom, scale, capped:scale < density * quality / 100};
}

class DesktopDisplay {
  constructor(frame, canvas, send) {
    this.frame = frame;
    this.canvas = canvas;
    this.send = send;
    this.limit = 5120;
    this.dialog = document.getElementById('display-options');
    this.key = 'te4.display.' + new URL('.', location.href).pathname;
    let saved;
    try { saved = JSON.parse(localStorage.getItem(this.key)); } catch {}
    this.select(saved?.quality, saved?.zoom);
    const open = document.getElementById('display-button');
    open.hidden = false;
    open.onclick = document.getElementById('full-display').onclick = () => this.open();
    document.getElementById('display-reset').onclick = () => {
      this.select(100, 100);
      this.change();
    };
    this.dialog.addEventListener('change', event => {
      if (['zoom', 'quality'].includes(event.target.name)) this.change();
    });
  }

  select(quality, zoom) {
    for (const [name, value] of [['quality', quality], ['zoom', zoom]]) {
      const choices = [...this.dialog.querySelectorAll('input[name=' + name + ']')];
      (choices.find(input => Number(input.value) === value) || choices[0]).checked = true;
    }
  }

  value(name) {
    return Number(this.dialog.querySelector('input[name=' + name + ']:checked').value);
  }

  // The in-game settings tab and the accessible browser dialog share
  // these controls. Leave Wasm before sending a resize back to the engine.
  set(name, value) {
    const option = [...this.dialog.querySelectorAll('input[name=' + name + ']')]
      .find(input => Number(input.value) === value);
    if (!option || option.checked) return;
    option.checked = true;
    queueMicrotask(() => this.change());
  }

  change() {
    try {
      localStorage.setItem(this.key, JSON.stringify({quality:this.value('quality'), zoom:this.value('zoom')}));
    } catch {} // Settings still work for this session without persistent storage.
    this.apply();
  }

  open() {
    if (document.querySelector('dialog[open]')) return;
    this.dialog.showModal();
    this.update();
  }

  size(quality = this.value('quality')) {
    const {width, height} = this.frame.getBoundingClientRect();
    if (width < 1 || height < 1) return;
    return desktopSize(width, height, window.devicePixelRatio || 1, quality, this.value('zoom'), this.limit);
  }

  update() {
    if (!this.dialog.open) return;
    const target = this.size();
    if (!target) return;
    const sizes = new Set();
    for (const input of this.dialog.querySelectorAll('input[name=quality]')) {
      const {width, height} = this.size(Number(input.value));
      input.parentElement.querySelector('small').textContent = width + ' × ' + height;
      sizes.add(width + 'x' + height);
    }
    document.getElementById('quality-note').textContent = sizes.size === 1 ?
      (target.capped ? '已达到渲染上限，各档分辨率相同。' : '窗口较小，各档分辨率相同。试试放大窗口或按 F11 全屏。') :
      '分辨率跟随窗口调整。原生最清晰，流畅模式更省显卡资源。';
    const {width, height} = this.canvas;
    document.getElementById('render-size').textContent = width + ' × ' + height;
    document.getElementById('display-status').textContent =
      this.pending || width !== target.width || height !== target.height ? '待更新，可先关闭游戏内弹窗' :
      target.capped ? '已达渲染上限' : '';
    const actual = Math.round(100 * target.zoom / target.scale);
    document.getElementById('zoom-note').textContent = Math.abs(actual - this.value('zoom')) > 1 ?
      '受窗口或分辨率限制，实际大小约为 ' + actual + '%。' :
      '放大会让文字和图块更大，同时减少可见的地图范围。';
  }

  apply() {
    clearTimeout(this.timer);
    const target = this.size();
    if (target && this.ready) this.send(target.width, target.height, target.zoom);
    this.update();
  }

  // Run once just before callMain, then debounce CSS resizes separately
  // from canvas attribute changes made by SDL itself.
  start(limit) {
    this.limit = Math.min(limit, 5120);
    this.ready = true;
    this.apply();
  }

  watch(fit) {
    let poll, hidden = false, pendingSize = false;
    const resized = () => {
      if (hidden) {
        pendingSize = true;
        return;
      }
      fit();
      clearTimeout(this.timer);
      this.timer = setTimeout(() => {
        this.timer = null;
        this.apply();
      }, 120);
    };
    let density, media;
    const checkDensity = () => {
      if (hidden || density === window.devicePixelRatio) return;
      density = window.devicePixelRatio;
      if (media) media.onchange = null;
      media = matchMedia('(resolution: ' + density + 'dppx)');
      media.onchange = checkDensity;
      resized();
    };
    const observer = new ResizeObserver(resized);
    observer.observe(this.frame);
    // A monitor switch can leave the CSS viewport unchanged and Chromium
    // can miss the media event. No layout reads on an unchanged display.
    this.visibility = value => {
      hidden = value;
      clearInterval(poll);
      if (hidden) {
        pendingSize ||= !!this.timer;
        clearTimeout(this.timer);
        this.timer = null;
      } else {
        if (density !== window.devicePixelRatio) checkDensity();
        else if (pendingSize) resized();
        pendingSize = false;
        poll = setInterval(checkDensity, 1000);
      }
    };
    this.visibility(document.hidden);
    this.stop = () => {
      this.ready = false;
      this.visibility = null;
      observer.disconnect();
      if (media) media.onchange = null;
      clearInterval(poll);
      clearTimeout(this.timer);
    };
  }
}

// Program caches, map targets and saved Lua effects must all see the same
// settings for the lifetime of the engine. Resize controls remain live.
function shaderOptions(saved) {
  const quality = [0, 1, 2].includes(saved?.quality) ? saved.quality : 1;
  const weather = [0, 1, 2].includes(saved?.weather) ? saved.weather : quality;
  // The native touch slider's +/- buttons adjust by one percent.
  const gamma = Number.isInteger(saved?.gamma) && saved.gamma >= 60 && saved.gamma <= 180 ? saved.gamma : 100;
  return {quality, weather, gamma};
}

class ShaderSettings {
  constructor(canReload) {
    this.canReload = canReload;
    this.key = 'te4.shaders.' + new URL('.', location.href).pathname;
    let saved;
    try { saved = JSON.parse(localStorage.getItem(this.key)); } catch {}
    this.current = shaderOptions(saved);
    this.forcedOff = new URLSearchParams(location.search).get('shaders') === 'off';
    if (this.forcedOff) this.current.quality = 0;
    this.group = document.getElementById('display-shaders');
    this.group.disabled = this.forcedOff;
    this.weather = document.getElementById('shader-weather');
    this.gamma = document.getElementById('shader-gamma');
    this.reload = document.getElementById('shader-reload');
    this.reload.onclick = () => {
      if (this.canReload() && !this.reload.hidden) location.reload();
    };
    this.select(this.current);
    this.group.addEventListener('input', event => {
      if (event.target.name === 'shaders') this.weather.value = event.target.value;
      this.save();
    });
    document.getElementById('display-reset').addEventListener('click', () => {
      if (this.forcedOff) return;
      this.select(shaderOptions());
      this.save();
    });
    document.getElementById('display-options').addEventListener('toggle', () => this.update());
    this.update();
  }

  select(options) {
    this.group.querySelector('input[name=shaders][value="' + options.quality + '"]').checked = true;
    this.weather.value = options.weather;
    this.gamma.value = options.gamma;
  }

  values() {
    return {quality:Number(this.group.querySelector('input[name=shaders]:checked').value),
      weather:Number(this.weather.value), gamma:Number(this.gamma.value)};
  }

  set(name, value) {
    if (this.forcedOff) return;
    const next = this.values();
    next[name] = value;
    if (shaderOptions(next)[name] !== value) return;
    if (name === 'quality') next.weather = value;
    this.select(next);
    this.save();
  }

  changed(next = this.values()) {
    return next.quality !== this.current.quality || (next.quality > 0 &&
      (next.weather !== this.current.weather || next.gamma !== this.current.gamma));
  }

  save() {
    try {
      localStorage.setItem(this.key, JSON.stringify(this.values()));
      this.failed = false;
    } catch { this.failed = true; }
    this.update();
  }

  update() {
    const next = this.values();
    const changed = this.changed(next);
    document.getElementById('shader-description').textContent = [
      '使用基础绘制。适合显卡负载过高或特效显示异常时使用。',
      '保留水面、树木和法术效果，地图和文字保持清晰。',
      '增加全屏扭曲、模糊与体积特效。高分辨率下建议使用独立显卡。'
    ][next.quality] + (!next.quality || !next.weather ? '' : next.weather === 1 ?
      '雾效宽高减半，长边最多 960 像素。' : '休息和自动移动期间，雾效临时切换为轻量。');
    document.getElementById('shader-tuning').hidden = !next.quality;
    document.getElementById('gamma-value').textContent = next.gamma + '%';
    this.reload.hidden = !changed || this.failed || this.forcedOff || !this.canReload();
    document.getElementById('shader-note').textContent = this.failed ? '浏览器无法保存设置，当前画面保持不变。' :
      this.forcedOff ? '网址参数已停用着色器。移除 shaders=off 后重新打开即可使用已保存的设置。' :
      !changed ? '着色器设置在重新载入游戏后生效。' :
      this.reload.hidden ? '已保存。请先保存角色并返回主菜单，再重新载入网页。' :
      '已保存。重启游戏即可应用新的着色器设置。';
  }
}

if (typeof module !== 'undefined') module.exports = {desktopSize, shaderOptions};
