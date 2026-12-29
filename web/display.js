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
    this.dialog.addEventListener('change', () => this.change());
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
    const resized = () => {
      fit();
      clearTimeout(this.timer);
      this.timer = setTimeout(() => this.apply(), 120);
    };
    let density, media;
    const checkDensity = () => {
      if (document.hidden || density === window.devicePixelRatio) return;
      density = window.devicePixelRatio;
      if (media) media.onchange = null;
      media = matchMedia('(resolution: ' + density + 'dppx)');
      media.onchange = checkDensity;
      resized();
    };
    const observer = new ResizeObserver(resized);
    observer.observe(this.frame);
    checkDensity();
    // A monitor switch can leave the CSS viewport unchanged and Chromium
    // can miss the media event. No layout reads on an unchanged display.
    const poll = setInterval(checkDensity, 1000);
    this.stop = () => {
      this.ready = false;
      observer.disconnect();
      if (media) media.onchange = null;
      clearInterval(poll);
      clearTimeout(this.timer);
    };
  }
}

if (typeof module !== 'undefined') module.exports = {desktopSize};
