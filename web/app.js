'use strict';
const byId = id => document.getElementById(id);
const canvas = byId('canvas');
const ime = byId('ime');
const frame = document.querySelector('main');
const panel = byId('panel');
const message = byId('message');
const statusLabel = byId('state');
const progress = document.querySelector('progress');
const params = new URLSearchParams(location.search);
const debug = params.get('debug') === '1';
const effects = new GameEffects(debug);
const sound = byId('sound');
const musicButton = byId('music');
const music = new LocalMusic(soundState);
let soundSupported = !!globalThis.AudioContext;
const touch = params.has('touch') ? params.get('touch') === '1' : matchMedia('(pointer: coarse)').matches;
const tools = byId('tools');
const toolOpen = byId('tool-open');
const header = document.querySelector('header');
document.body.classList.toggle('touch', touch);
toolOpen.onclick = showTools;
// Release the modal before the action opens a second dialog or the IME.
header.addEventListener('click', event => {
  if (tools.open && event.target.closest('button:enabled')) tools.close();
}, true);
if (touch) {
  byId('back').hidden = false;
  byId('help').title = '触控操作指南';
  byId('help').querySelector('span').textContent = '操作';
}
// Establish one stable touch layout at boot. Reflowing Lua dialogs while
// the soft keyboard opens or the browser's address bar moves loses focus.
const landscapeHeight = Math.max(1, Math.min(innerWidth, innerHeight));
const ratio = Math.max(innerWidth, innerHeight) / landscapeHeight;
const touchWidth = 2 * Math.round(308 * Math.max(1.625, Math.min(2.25, ratio)));
const touchScale = Math.max(1, Math.min(1.55, 616 / landscapeHeight));
let running = false, scene = -1, transferring = false, ended = false;
let toolsInMenu = false;
let settingsRevision = 0;
let cleanExit = false, startupRecovery = false;
let noticeTimer, shownSave, shownFailure;
const desktop = touch ? null : new DesktopDisplay(frame, canvas, (w, h, zoom) => {
  if (!ended && !Module._te4_browser_resize(w, h, zoom)) console.warn('Unsupported game size', w, h, zoom);
});
const shaders = new ShaderSettings(() => running && scene === 0 && addons.reachedMenu && ime.hidden && !ended && !transferring &&
  !addons.busy && !automatic.busy && !saves.pending && !saves.failure && !saves.aborted);
if (touch) {
  byId('display-button').hidden = false;
  byId('display-reset').hidden = shaders.forcedOff;
  byId('display-button').onclick = () => byId('display-options').showModal();
}

function showTools() {
  if (!document.querySelector('dialog[open]')) tools.showModal();
}

// A keyboard fallback also works while the normal game menu is unavailable.
let relayControlRelease = false;
document.addEventListener('keydown', event => {
  if (!event.ctrlKey || event.altKey || event.metaKey || event.shiftKey || event.code !== 'Comma' ||
      event.isComposing || event.keyCode === 229 || ime.classList.contains('composing')) return;
  if (event.target !== ime && event.target !== canvas && !tools.open) return;
  event.preventDefault();
  event.stopImmediatePropagation();
  if (event.repeat) return;
  if (tools.open) tools.close();
  else {
    relayControlRelease = event.target === canvas;
    showTools();
  }
}, true);
// SDL saw Control go down on the canvas. Once focus moves to the modal it
// will miss the matching keyup and treat the next action as Ctrl + key.
document.addEventListener('keyup', event => {
  if (!relayControlRelease || event.key !== 'Control') return;
  relayControlRelease = false;
  if (event.target !== canvas) canvas.dispatchEvent(new KeyboardEvent('keyup', event));
}, true);

function notifyPlayer(text, duration, saved = false) {
  if (!running) return;
  const notice = byId('notice');
  clearTimeout(noticeTimer);
  notice.textContent = text;
  notice.classList.toggle('saved', saved);
  notice.hidden = false;
  noticeTimer = setTimeout(() => { notice.hidden = true; }, duration);
}

const offlineState = byId('offline-state');
offlineState.addEventListener('te4-update', () => notifyPlayer(offlineState.dataset.updateReady, 6500));

function endSession(reason, error) {
  if (ended || panel.dataset.failed) return;
  running = false;
  byId('notice').hidden = true;
  ended = true;
  cleanExit = !error;
  desktop?.stop?.();
  effects.close();
  music.close();
  document.body.classList.remove('playing');
  for (const dialog of document.querySelectorAll('dialog[open]')) dialog.close();
  textFocus(0, false);
  controls();
  panel.hidden = false;
  progress.hidden = true;
  byId('restart').hidden = false;
  if (startupRecovery) {
    byId('rescue').hidden = false;
    byId('archive').classList.add('rescue');
    byId('save-note').textContent = '可以先下载上次成功保存的进度。';
  }
  message.textContent = String(reason);
  if (error) {
    panel.dataset.failed = '1';
    console.error('ToME4', reason);
    statusLabel.className = 'failure';
    statusLabel.textContent = '无法运行';
  } else saves.update(saves);
}

function fit() {
  if (!canvas.width || !canvas.height) return;
  if (desktop) {
    const {width, height} = frame.getBoundingClientRect();
    const scale = Math.min(width / canvas.width, height / canvas.height);
    // Avoid a fractional CSS offset or a one-pixel seam after rounding a
    // high-density drawing buffer. Keep the old aspect while resize is pending.
    const fitted = (side, space) => Math.abs(side * scale - space) <= 1 ? '100%' : side * scale + 'px';
    canvas.style.width = fitted(canvas.width, width);
    canvas.style.height = fitted(canvas.height, height);
    desktop.update();
    return;
  }
  const scale = Math.min(frame.clientWidth / canvas.width, frame.clientHeight / canvas.height);
  canvas.style.width = Math.floor(canvas.width * scale) + 'px';
  canvas.style.height = Math.floor(canvas.height * scale) + 'px';
}

function focusGame() {
  if (running && !document.querySelector('dialog[open]')) {
    (ime.hidden ? canvas : ime).focus({preventScroll:true});
  }
}

// SDL's browser backend consumes PointerEvents. Some touch implementations
// cancel or stop moving the pointers once a second finger arrives. While two
// contacts are on the map, use Touch identifiers and feed SDL one stream.
// The engine retains hit testing, gesture ownership, anchoring and zoom limits.
function bindMapPinch() {
  const pointers = new Map(), contacts = new Map();
  const forwarded = new WeakSet();
  let nextId = 1000000;
  const onMap = () => running && scene === 2 && !document.querySelector('dialog[open]');
  function send(type, id, pos) {
    const event = new PointerEvent(type, {
      bubbles:true, cancelable:true, pointerId:id, pointerType:'touch',
      button:type === 'pointermove' ? -1 : 0, buttons:type === 'pointerup' || type === 'pointercancel' ? 0 : 1,
      clientX:pos.clientX, clientY:pos.clientY
    });
    forwarded.add(event);
    canvas.dispatchEvent(event);
  }

  function pointer(event) {
    if (event.pointerType !== 'touch' || forwarded.has(event)) return;
    const id = event.pointerId;
    if (event.type === 'pointerdown') {
      if (onMap()) pointers.set(id, event);
    } else if (pointers.has(id)) {
      if (contacts.size) {
        event.stopImmediatePropagation();
        return;
      }
      if (event.type === 'pointermove') {
        pointers.set(id, event);
        // SDL treats button 0 as a fresh press, cancelling the previous one.
        if (event.button !== -1) {
          event.stopImmediatePropagation();
          send('pointermove', id, event);
        }
      } else pointers.delete(id);
    }
  }
  for (const type of ['pointerdown','pointermove','pointerup','pointercancel','pointerleave'])
    canvas.addEventListener(type, pointer, true);

  function handle(event) {
    if (!contacts.size && (!onMap() || event.type !== 'touchstart' || event.targetTouches.length < 2)) return;
    event.preventDefault();
    if (event.type === 'touchstart') {
      const pending = new Map(pointers);
      for (const id of contacts.values()) pending.delete(id);
      for (const point of Array.from(event.targetTouches)) {
        if (contacts.has(point.identifier)) continue;
        // A native pointerdown usually precedes touchstart. Reuse its SDL
        // finger even if movement was coalesced between the two events.
        let id, best = Infinity;
        for (const [key, pos] of pending) {
          const distance = Math.hypot(pos.clientX - point.clientX, pos.clientY - point.clientY);
          if (distance < best) { best = distance; id = key; }
        }
        if (id === undefined) {
          id = ++nextId;
          send('pointerdown', id, point);
        } else pending.delete(id);
        contacts.set(point.identifier, id);
        pointers.set(id, point);
      }
      for (const [id, pos] of pending) {
        send('pointercancel', id, pos);
        pointers.delete(id);
      }
    } else {
      const move = event.type === 'touchmove';
      for (const point of Array.from(event.changedTouches)) {
        const id = contacts.get(point.identifier);
        if (id === undefined) continue;
        send(move ? 'pointermove' : event.type === 'touchend' ? 'pointerup' : 'pointercancel', id, point);
        if (move) pointers.set(id, point);
        else {
          contacts.delete(point.identifier);
          pointers.delete(id);
        }
      }
    }
  }
  for (const type of ['touchstart','touchmove','touchend','touchcancel'])
    canvas.addEventListener(type, handle, {passive:false});
  for (const type of ['gesturestart','gesturechange'])
    canvas.addEventListener(type, event => {
      if (contacts.size || onMap()) event.preventDefault();
    }, {passive:false});
  function cancel() {
    for (const [id, point] of pointers) send('pointercancel', id, point);
    contacts.clear();
    pointers.clear();
  }
  window.addEventListener('blur', cancel);
  document.addEventListener('visibilitychange', () => { if (document.hidden) cancel(); });
}
if (touch && window.PointerEvent) bindMapPinch();

// Canvas alone cannot request an IME. Let a native input compose/paste text,
// then give SDL the committed codepoints, never the composition keystrokes.
let field = 0;
function textFocus(id, active) {
  if (active ? id === field : id && id !== field) return;
  field = active ? id : 0;
  ime.value = '';
  ime.classList.remove('composing');
  ime.hidden = !field;
  byId('type').hidden = !field || !touch;
  focusGame();
}

function commitText() {
  if (!field || ime.classList.contains('composing')) return;
  const text = ime.value;
  ime.value = '';
  for (const key of text) {
    canvas.dispatchEvent(new KeyboardEvent('keypress', {key, bubbles:true, cancelable:true}));
  }
}
function pressGameKey(key) {
  for (const type of ['keydown', 'keyup'])
    canvas.dispatchEvent(new KeyboardEvent(type, {key, code:key, bubbles:true, cancelable:true}));
}
ime.addEventListener('compositionstart', () => ime.classList.add('composing'));
ime.addEventListener('compositionend', () => {
  ime.classList.remove('composing');
  // Some browsers send the final input event after compositionend.
  setTimeout(commitText, 0);
});
ime.addEventListener('input', event => { if (!event.isComposing) commitText(); });
// A soft keyboard can send only a beforeinput edit (or an unidentified
// key with code 229). While composing, deletion belongs to the IME.
ime.addEventListener('beforeinput', event => {
  if (!field || event.isComposing || ime.classList.contains('composing')) return;
  const key = event.inputType === 'deleteContentBackward' ? 'Backspace' :
    event.inputType === 'deleteContentForward' ? 'Delete' :
    event.inputType === 'insertLineBreak' ? 'Enter' : null;
  if (!key) return;
  event.preventDefault();
  pressGameKey(key);
});
for (const type of ['keydown','keyup']) {
  ime.addEventListener(type, event => {
    if (event.isComposing || event.keyCode === 229 || ime.classList.contains('composing')) return;
    if (!/^(Arrow(Up|Down|Left|Right)|Backspace|Delete|Home|End|Escape|Enter|Tab)$/.test(event.key)) return;
    event.preventDefault();
    // Some virtual keyboards supply a usable key but no physical code.
    canvas.dispatchEvent(new KeyboardEvent(type, event.code ? event : {
      key:event.key, code:event.key, bubbles:true, cancelable:true,
      ctrlKey:event.ctrlKey, altKey:event.altKey, shiftKey:event.shiftKey, metaKey:event.metaKey
    }));
  });
}
canvas.addEventListener('pointerdown', event => {
  const rect = frame.getBoundingClientRect();
  ime.style.left = Math.max(0, Math.min(event.clientX - rect.left, rect.width - 264)) + 'px';
  ime.style.top = Math.max(0, Math.min(event.clientY - rect.top + 18, rect.height - 38)) + 'px';
});
canvas.addEventListener('pointerup', focusGame);
// A tap can open the text editor before Chromium synthesizes mousedown.
// Keep that compatibility event from moving focus back to the canvas.
if (touch) canvas.addEventListener('mousedown', event => {
  if (field) event.preventDefault();
});

// Firefox and other browsers may consume Ctrl+W, Ctrl+Tab, etc. before
// dispatching the second key. A physical Backquote chord puts Ctrl into
// SDL's modifier state without pressing a browser accelerator. Delay the
// prefix until another key so tapping Backquote still sends a normal key.
if (desktop) {
  let prefix = null, virtual = false;
  const physical = new Set();
  function control(type, code = 'ControlRight') {
    canvas.dispatchEvent(new KeyboardEvent(type, {
      key:'Control', code, location:code === 'ControlRight' ? 2 : 1,
      ctrlKey:type === 'keydown', bubbles:true, cancelable:true
    }));
  }
  function release(tap) {
    const held = prefix;
    prefix = null;
    if (virtual) {
      virtual = false;
      if (!physical.has('ControlRight')) control('keyup');
    } else if (tap && held) {
      for (const type of ['keydown', 'keyup'])
        canvas.dispatchEvent(new KeyboardEvent(type, held));
    }
  }
  canvas.addEventListener('keydown', event => {
    if (!event.isTrusted || !running || field || event.isComposing || event.keyCode === 229) return;
    if (event.key === 'Control') {
      physical.add(event.code);
      return;
    }
    if (event.code === 'Backquote' && (prefix || (!event.ctrlKey && !event.shiftKey &&
        !event.altKey && !event.metaKey && event.key !== 'Dead'))) {
      event.preventDefault();
      event.stopImmediatePropagation();
      if (!event.repeat) prefix = event;
      return;
    }
    if (!prefix || event.ctrlKey || event.metaKey || event.key === 'Shift' || event.key === 'Alt') return;
    event.preventDefault();
    if (!virtual) {
      virtual = true;
      control('keydown');
    }
  }, true);
  canvas.addEventListener('keyup', event => {
    if (!prefix || event.code !== 'Backquote' || !event.isTrusted) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    release(true);
  }, true);
  document.addEventListener('keyup', event => {
    if (event.key === 'Control') physical.delete(event.code);
  }, true);
  function clear() {
    release(false);
    for (const code of physical) control('keyup', code);
    physical.clear();
  }
  canvas.addEventListener('blur', clear);
  window.addEventListener('blur', clear);
  document.addEventListener('visibilitychange', () => { if (document.hidden) clear(); });
  // If the browser takes a real Ctrl chord, ask before losing the game.
  // This is a last resort only; ordinary navigation has no extra prompt.
  window.addEventListener('beforeunload', event => {
    if (physical.size && !ended) {
      clear();
      event.preventDefault();
      event.returnValue = true;
    }
  });
}

canvas.oncontextmenu = event => event.preventDefault();
canvas.addEventListener('keydown', event => {
  if ((event.ctrlKey || event.metaKey) && event.code === 'KeyS') {
    event.preventDefault();
    if (byId('save').disabled || event.repeat) {
      event.stopImmediatePropagation();
    } else if (event.metaKey && !event.ctrlKey) {
      event.stopImmediatePropagation();
      Module._te4_browser_save();
    }
  }
});
canvas.addEventListener('pointerdown', focusGame);
canvas.addEventListener('webglcontextlost', () => endSession('图形设备连接中断，请重新启动游戏。', true));
byId('restart').onclick = byId('refresh').onclick = () => location.reload();
byId('full').hidden = !document.fullscreenEnabled;
const displayFull = matchMedia('(display-mode: fullscreen)');
let hideFullTools;
function syncFullscreen() {
  ++settingsRevision;
  const pageFull = !!document.fullscreenElement;
  if (desktop) {
    const full = pageFull || displayFull.matches;
    const strip = byId('full-tools');
    strip.hidden = !full;
    byId('exit-full').hidden = !pageFull;
    byId('exit-hint').hidden = pageFull;
    clearTimeout(hideFullTools);
    if (full) {
      strip.classList.add('show');
      hideFullTools = setTimeout(() => strip.classList.remove('show'), 3000);
    }
  } else {
    const full = byId('full');
    full.title = pageFull ? '退出全屏' : '全屏';
    full.setAttribute('aria-label', full.title);
    full.querySelector('span').textContent = full.title;
  }
  focusGame();
}
if (desktop) {
  syncFullscreen();
  displayFull.addEventListener('change', syncFullscreen);
  // Firefox on X11 can deliver a stream of trusted keydowns with repeat
  // false while Escape is held. Keep a single press through focus changes
  // between a settings dialog and the canvas, without filtering IME relays.
  const held = new Set();
  let exitTimer;
  window.addEventListener('blur', () => { held.clear(); clearTimeout(exitTimer); });
  document.addEventListener('fullscreenchange', () => clearTimeout(exitTimer));
  // SDL consumes function keys. Leave plain F11's default action to the
  // browser instead of entering a second, nested fullscreen mode.
  for (const type of ['keydown', 'keyup']) {
    document.addEventListener(type, event => {
      const key = event.key;
      if (key !== 'Escape' && key !== 'F9' && key !== 'F11') return;
      const down = type === 'keydown';
      if (!down && event.isTrusted) {
        held.delete(key);
        if (key === 'Escape') clearTimeout(exitTimer);
      }
      if (event.isComposing || event.keyCode === 229 || ime.classList.contains('composing')) return;
      const plain = !event.altKey && !event.ctrlKey && !event.shiftKey && !event.metaKey;
      if (down && event.isTrusted && plain) {
        if (held.has(key) || event.repeat) {
          event.stopImmediatePropagation();
          // Let the browser handle its own long-press exit gesture.
          if (key !== 'Escape') event.preventDefault();
          return;
        }
        held.add(key);
        // Back up the browser's hold-to-exit gesture on platforms where
        // each repeat restarts its timer. Never toggle browser F11 mode.
        if (key === 'Escape' && document.fullscreenElement === frame) {
          exitTimer = setTimeout(() => {
            if (document.fullscreenElement === frame) document.exitFullscreen();
          }, 1200);
        }
      }
      if (plain && key === 'F11') {
        event.stopImmediatePropagation();
        if (document.fullscreenElement || event.repeat) {
          event.preventDefault();
          if (down && !event.repeat) document.exitFullscreen();
        }
        return;
      }
      if (event.target !== canvas && event.target !== ime) return;
      if (plain && key === 'F9' && running) {
        event.preventDefault();
        event.stopImmediatePropagation();
        if (down && !event.repeat && !transferring) pressGameKey('Escape');
      } else if (down && key === 'Escape') {
        // With browser keyboard lock a short press belongs to SDL. The
        // browser retains its long-press escape hatch.
        event.preventDefault();
        if (event.repeat) event.stopImmediatePropagation();
      }
    }, true);
  }
}
async function toggleFullscreen() {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else if (desktop && displayFull.matches) notifyPlayer('请按 F11 退出浏览器全屏。', 3000);
    else if (touch) await document.documentElement.requestFullscreen();
    else await frame.requestFullscreen({keyboardLock:'browser'});
  } catch (error) {
    // Some engines no longer have a user gesture when SDL handles a tap.
    // Offer a direct button the player can press without leaving the game.
    showTools();
    byId('full').focus();
    console.warn('Fullscreen unavailable', error);
  }
  focusGame();
}
byId('full').onclick = toggleFullscreen;
byId('exit-full').onclick = () => document.exitFullscreen();
document.addEventListener('fullscreenchange', syncFullscreen);

for (const dialog of document.querySelectorAll('dialog')) {
  dialog.addEventListener('close', () => {
    // Ctrl+, can change settings while the game's tab is still open.
    if (dialog === tools || dialog === byId('display-options')) ++settingsRevision;
    focusGame();
  });
  dialog.addEventListener('click', event => {
    if (event.target !== dialog || (dialog === addons.dialog && addons.busy)) return;
    const box = dialog.getBoundingClientRect();
    if (event.clientX < box.left || event.clientY < box.top ||
        event.clientX > box.right || event.clientY > box.bottom) dialog.close();
  });
}
byId('help').onclick = () => byId('guide').showModal();
byId('back').onclick = byId('full-menu').onclick = () => {
  focusGame();
  pressGameKey('Escape');
};
byId('type').onclick = () => {
  ime.focus({preventScroll:true});
  navigator.virtualKeyboard?.show?.();
};

function soundState() {
  sound.disabled = !running || !soundSupported;
  sound.title = !soundSupported ? '浏览器无法播放音效' :
    (effects.enabled ? '关闭音效' : '开启音效') +
    (effects.local.size ? '（本地原版，缺失时使用合成音效）' : '（合成音效）');
  sound.setAttribute('aria-pressed', String(effects.enabled));
  musicButton.hidden = !music.archive;
  musicButton.disabled = !running || !globalThis.AudioContext;
  const previousTitle = musicButton.title;
  musicButton.title = music.error || (!globalThis.AudioContext ? '浏览器无法播放音乐' :
    !music.enabled ? '开启背景音乐' : music.wanted.size ? '关闭背景音乐' : '音乐已开启，当前场景暂无匹配曲目');
  if (music.error && previousTitle !== music.error && !shownFailure) notifyPlayer(music.error, 4500);
  musicButton.classList.toggle('error', !!music.error);
  musicButton.setAttribute('aria-pressed', String(music.enabled));
}
musicButton.onclick = () => {
  if (music.enabled) music.disable();
  else music.enable().then(() => {
    if (music.enabled && !music.wanted.size && !shownFailure) notifyPlayer(musicButton.title, 3000);
  }).catch(error => {
    console.warn('Music unavailable', error);
    music.disable();
    music.error = '无法开启背景音乐，请点击重试';
    ++settingsRevision;
    soundState();
  });
  focusGame();
};
sound.onclick = () => {
  if (effects.enabled) effects.disable();
  else effects.enable().catch(error => {
    console.warn('Audio unavailable', error);
    effects.disable();
    soundSupported = false;
    ++settingsRevision;
    notifyPlayer('浏览器无法开启音效。', 3000);
    soundState();
  });
  soundState();
  focusGame();
};
// Some browsers keep delivering animation frames to a hidden game. Stop
// Emscripten's scheduler too. Only resume a loop that we actually paused.
// IDBFS still flushes closed archives. A save between Lua yields continues
// on the next visible frame, never by persisting an incomplete archive.
let pageAway = false, backgrounded = document.hidden, resumeStartup;
function waitForForeground() {
  // Startup is sequential: at most one stage can be waiting for the page.
  if (backgrounded) return new Promise(resolve => { resumeStartup = resolve; });
}
function gameVisibility() {
  const hidden = pageAway || document.hidden;
  if (backgrounded === hidden) return;
  backgrounded = hidden;
  desktop?.visibility?.(hidden);
  if (hidden) {
    if (running) Module.pauseMainLoop();
    effects.silence();
  } else {
    if (running) Module.resumeMainLoop();
    effects.resume(true);
    resumeStartup?.();
    resumeStartup = null;
  }
  music.visibility(hidden);
}
document.addEventListener('visibilitychange', gameVisibility);
window.addEventListener('pagehide', () => { pageAway = true; gameVisibility(); });
window.addEventListener('pageshow', () => { pageAway = false; gameVisibility(); });
for (const event of ['pointerdown', 'keydown']) canvas.addEventListener(event, () => {
  if (backgrounded) return;
  effects.resume();
  if (music.enabled) music.visibility();
});

// Numeric values form the small shared interface for the Lua settings tab.
// Validate against the existing controls. Never let an add-on select a DOM
// element or invoke an arbitrary method through this interface.
function webSetting(key, value) {
  const write = value !== undefined;
  switch (key) {
    case 'revision': return settingsRevision;
    case 'quality': case 'zoom':
      if (!desktop) return -1;
      if (write) desktop.set(key, value);
      return desktop.value(key);
    case 'width': return canvas.width;
    case 'height': return canvas.height;
    case 'shaders': case 'weather': case 'gamma': {
      const option = key === 'shaders' ? 'quality' : key;
      if (write) shaders.set(option, value);
      return shaders.values()[option];
    }
    case 'locked': return shaders.forcedOff;
    case 'changed': return shaders.failed ? -1 : +shaders.changed();
    case 'reset':
      if (write) {
        desktop?.set('quality', 100);
        desktop?.set('zoom', 100);
        if (!shaders.forcedOff) {
          shaders.select(shaderOptions());
          shaders.save();
        }
      }
      return 0;
    case 'sound': case 'music': {
      const button = key === 'sound' ? sound : musicButton;
      const player = key === 'sound' ? effects : music;
      if (button.hidden) return -1;
      if (button.disabled) return -2;
      if (write && !!value !== player.enabled) button.click();
      return +player.enabled;
    }
    case 'fullscreen':
      if (!document.fullscreenEnabled && !displayFull.matches) return -1;
      if (write) queueMicrotask(toggleFullscreen);
      return +(!!document.fullscreenElement || displayFull.matches);
    case 'install': return !byId('install').hidden;
    case 'offline': return !byId('offline').hidden || !byId('updates').hidden;
    default: return -1;
  }
}

function openWebPanel(name) {
  if (!running || ended || transferring || document.querySelector('dialog[open]')) return;
  if (name === 'restart') {
    shaders.update();
    // Recheck the idle main menu, save queue and add-on transactions.
    if (!shaders.reload.hidden) shaders.reload.click();
    else notifyPlayer('请先保存并回到主菜单，等待写入完成后再重启。', 4000);
    return;
  }
  if (name === 'tools') return showTools();
  if (name === 'offline') {
    byId('files').click();
    const section = byId('updates').hidden ? byId('offline') : byId('updates');
    if (!section.hidden) section.scrollIntoView({block:'start'});
    return;
  }
  if (['files', 'addons', 'install', 'help'].includes(name) && !byId(name).hidden)
    byId(name).click();
}

function controls() {
  if (byId('display-options').open) shaders.update();
  soundState();
  addons.controls();
  // Safe startup, failed writes and mobile text input must stay accessible
  // even if there is no Lua menu. Neither playing nor the title needs a bar.
  const failure = !!saves.failure;
  const tab = touch && running && scene === 1 && !toolsInMenu && !failure;
  toolOpen.hidden = !failure && !tab && !ended;
  toolOpen.classList.toggle('tab', tab);
  toolOpen.classList.toggle('failure', failure);
  toolOpen.querySelector('span').textContent = failure ? '写入失败' : '快捷工具';
  toolOpen.setAttribute('aria-label', failure ? '写入失败，打开快捷工具重试' : '快捷工具');
  byId('back').disabled = byId('full-menu').disabled = !running || transferring;
  byId('refresh').disabled = saves.pending || transferring;
  byId('save').disabled = !running || scene !== 2 || saves.saving || transferring;
  byId('files').disabled = !(running || startupRecovery || cleanExit && saves.failure) || transferring;
  byId('rescue').disabled = transferring;
  byId('restart').disabled = cleanExit && saves.pending && !saves.failure;
  byId('restore-note').hidden = scene === 0;
  byId('import').hidden = !running || scene !== 0;
  byId('import').disabled = !running || transferring || saves.pending;
  byId('clear-history').disabled = transferring || automatic.busy;
  for (const button of byId('history-list').querySelectorAll('button')) {
    button.disabled = transferring || (button.dataset.restore !== undefined &&
      (saves.pending || !running || scene !== 0));
  }
}

const copies = new SaveHistory();
const automatic = new AutoBackup(copies, () => {
  if (byId('archive').open) showHistory();
});
const saves = new LocalSaves(state => {
  if (state.lastSave) automatic.observe(state, Module.FS);
  if (!ended || cleanExit) {
    const saving = state.character || state.saving || state.writingCharacter || cleanExit && state.pending;
    statusLabel.textContent = state.failure ? '写入失败' : saving ? '正在保存…' :
      cleanExit ? '游戏已退出' :
      state.lastSave ? '已保存 ' + state.lastSave.toLocaleTimeString('zh-CN', {hour12:false}) :
      running ? '本地存档' : '准备启动';
    statusLabel.className = state.failure ? 'failure' : saving ? 'pending' : '';
    byId('retry').hidden = !state.failure;
    byId('storage-warning').hidden = !state.failure;
    if (state.failure && !shownFailure) notifyPlayer('存档写入失败，请备份角色并重试。', 6000);
    if (shownFailure && !state.failure) byId('notice').hidden = true;
    if (state.lastSave && state.lastSave !== shownSave && !state.failure && !saving) {
      notifyPlayer(statusLabel.textContent, 2000, true);
    }
    shownFailure = !!state.failure;
    shownSave = state.lastSave;
    if (cleanExit) message.textContent = state.failure ? '写入失败。请下载角色备份，检查存储空间后重试。' :
      saving ? '正在写入存档，请稍候。' : '游戏已退出。';
  }
  if (byId('archive').open) describeArchive();
  else controls();
});
const addons = new WebAddonManager(() => ({
  menu: running && scene === 0,
  recovery: ended && !cleanExit,
  transfer: transferring,
  pending: saves.pending && !ended
}));
if (typeof OfflineGame !== 'undefined') {
  // If the installed assets are gone, there is no main menu to reach.
  // Only the explicit update button on the backup page can restart then.
  OfflineGame.watch(manual => (running && scene === 0 && addons.reachedMenu ||
    manual && startupRecovery && ended && byId('archive').open) &&
    !addons.busy && !transferring && !automatic.busy && !saves.pending &&
    !saves.failure && !saves.aborted && ime.hidden &&
    !document.querySelector(manual ? 'dialog[open]:not(#archive)' : 'dialog[open]'));
}
byId('retry').onclick = () => {
  saves.flush();
  focusGame();
};
byId('save').onclick = () => {
  focusGame();
  Module._te4_browser_save();
};

function report(text, error = false) {
  byId('result').textContent = text;
  byId('result').classList.toggle('error', error);
}

function describeArchive() {
  const count = Characters.list(Module.FS).length;
  byId('characters').textContent = count ? '可备份 ' + count + ' 个角色' : '还没有已保存的角色';
  byId('export').disabled = !count || transferring || saves.saving;
  controls();
}
byId('rescue').onclick = byId('files').onclick = () => {
  report('');
  describeArchive();
  showProtection();
  showHistory();
  byId('archive').showModal();
};

let checkingProtection = false;
async function showProtection(request = false) {
  if (checkingProtection) return;
  checkingProtection = true;
  const button = byId('protect'), label = byId('protection-state');
  button.disabled = true;
  label.textContent = request ? '正在申请持久存储…' : '正在检查存储保护…';
  const status = await protectionStatus(navigator.storage, request);
  label.textContent = {
    protected:'已启用持久存储，可降低空间不足时被清理的风险。',
    available:'空间不足时，浏览器可能清理存档。',
    unsupported:'浏览器未提供存储保护，请定期下载备份。',
    denied:'浏览器未批准持久存储。仍可保存，请定期下载备份。'
  }[status];
  label.classList.toggle('protected', status === 'protected');
  button.hidden = status !== 'available' && status !== 'denied';
  button.disabled = false;
  checkingProtection = false;
}
byId('protect').onclick = () => showProtection(true);

function downloadBackup(data, date, suffix = '') {
  const link = document.createElement('a');
  link.href = URL.createObjectURL(data);
  link.download = 'ToME4-' + date.toISOString().slice(0, 10) + suffix + '.te4web';
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  report('备份已生成，请在浏览器中确认下载。');
}

let historyView = 0;
async function showHistory() {
  const view = ++historyView;
  const list = byId('history-list'), state = byId('history-state');
  const clear = byId('clear-history');
  clear.disabled = automatic.busy || transferring;
  state.textContent = automatic.busy ? '正在创建备份…' : '正在读取备份…';
  try {
    const entries = await copies.list();
    if (view !== historyView) return;
    state.textContent = automatic.error || (automatic.busy ? '正在创建备份…' :
      entries.length ? (startupRecovery ? '可下载已有副本，游戏启动后再从主菜单恢复。' :
        scene === 0 ? '只恢复缺失的角色。同名进度请下载后在另一浏览器恢复。' :
        '保留最近两份副本。回到主菜单后可恢复缺失的角色。') :
      '保存游戏后会在这里保留最近两份副本。');
    state.classList.toggle('error', !!automatic.error);
    list.replaceChildren();
    clear.hidden = startupRecovery || !entries.length;
    for (const entry of entries) {
      const row = document.createElement('div');
      const summary = document.createElement('span');
      const date = new Date(entry.saved);
      summary.textContent = (entry === entries[0] ? '最新　' : '上次　') +
        date.toLocaleString('zh-CN', {hour12:false}) + ' · ' +
        entry.count + ' 个角色 · ' + (entry.bytes / 1048576).toFixed(2) + ' MiB';
      const download = document.createElement('button');
      download.textContent = '下载';
      download.onclick = () => transfer(async () =>
        downloadBackup(await copies.read(entry.id), date, '-auto-' + entry.id));
      row.append(summary, download);
      if (scene === 0 && running) {
        const restore = document.createElement('button');
        restore.dataset.restore = '';
        restore.textContent = '恢复';
        restore.onclick = () => transfer(async () => restoreBackup(await copies.read(entry.id)));
        row.append(restore);
      }
      list.append(row);
    }
    controls();
  } catch {
    if (view !== historyView) return;
    list.replaceChildren();
    clear.hidden = true;
    state.textContent = '无法读取自动备份，请手动下载角色备份。';
  }
}

byId('clear-history').onclick = async () => {
  if (automatic.busy || !confirm('清除本浏览器的自动备份？当前角色存档和已下载的文件会保留。')) return;
  await transfer(async () => {
    await copies.clear();
    await showHistory();
    report('已清除自动备份，当前角色未改变。');
  });
};

async function transfer(action) {
  if (transferring) return;
  transferring = true;
  describeArchive();
  try {
    await action();
  } catch (error) {
    report('操作失败。' + error.message, true);
  } finally {
    transferring = false;
    describeArchive();
  }
}

byId('export').onclick = () => transfer(async () =>
  downloadBackup(await Characters.pack(Module.FS), new Date()));

byId('import').onclick = () => byId('upload').click();
byId('upload').onchange = event => {
  const file = event.target.files[0];
  event.target.value = '';
  if (!file || transferring || scene !== 0) return;
  return transfer(() => restoreBackup(file));
};

async function restoreBackup(file) {
  const records = await Characters.unpack(file);
  if (scene !== 0 || saves.pending || !running) throw new Error('请回到主菜单，等待保存完成后再试。');
  const ids = Characters.restore(Module.FS, records);
  if (!ids.length) {
    report('本地已有全部同名角色，未修改存档。');
    return;
  }
  saves.flush();
  const same = records.size - ids.length;
  report('已加入 ' + ids.length + ' 个角色。' + (same ? '已跳过 ' + same + ' 个同名角色。' : '') +
    '请等待写入完成后刷新主菜单。');
  byId('refresh').hidden = false;
}
function packProgress(bytes, start, end, label) {
  let next = 0;
  const total = (bytes / 1048576).toFixed(1);
  return loaded => {
    if (ended || (loaded < next && loaded !== bytes)) return;
    next = loaded + 104858;
    progress.value = start + (end - start) * loaded / bytes;
    message.textContent = label + '　' + (loaded / 1048576).toFixed(1) + ' / ' + total + ' MiB';
  };
}

async function fetchPack() {
  async function get(file) {
    const response = await fetch(file, {cache:file === 'assets.json' ? 'no-cache' : 'no-store'}).catch(() => null);
    if (!response?.ok) throw new Error('无法读取 ' + file.split('?')[0] + '，请检查连接和站点文件后重试。');
    return response;
  }
  const index = await get('assets.json');
  const manifest = await index.json().catch(() => null);
  if (!manifest || !Array.isArray(manifest.files) || !Number.isSafeInteger(manifest.bytes) || manifest.bytes <= 0 ||
      !/^[a-f0-9]{64}$/.test(manifest.version)) throw new Error('资源索引损坏，请更新站点文件。');
  const shared = await OfflineGame?.onlinePack(manifest, packProgress(manifest.bytes, 0, 80, '正在下载素材'));
  if (shared) return {manifest, ...shared};
  const data = await get('assets.bin?v=' + manifest.version + '&decode=1');
  if (data.headers.get('X-TE4-Pack') === 'expanded') return {manifest, expanded:data};
  return {manifest, body:data.body};
}

async function expandPack(body, bytes, expected, downloaded = false) {
  let loaded = 0;
  const report = packProgress(bytes, downloaded ? 80 : 0, 92, '加载游戏资源');
  const stream = body.pipeThrough(new TransformStream({
    transform(block, out) {
      loaded += block.length;
      report(loaded);
      out.enqueue(block);
    }
  })).pipeThrough(new DecompressionStream('gzip'));
  // Bound the stream before asking the browser to assemble the MEMFS buffer.
  let expanded = 0;
  const checked = stream.pipeThrough(new TransformStream({
    transform(chunk, controller) {
      expanded += chunk.byteLength;
      if (expanded > expected) throw new Error('游戏资源大小不符，请刷新重试。');
      controller.enqueue(chunk);
    }
  }));
  const content = new Uint8Array(await new Response(checked).arrayBuffer());
  if (loaded !== bytes || content.length !== expected) throw new Error('游戏资源不完整，请刷新重试。');
  return content;
}

async function assets(fs) {
  message.textContent = '正在读取游戏资源';
  const {manifest, body, expanded, cached, downloaded} = await (Module.embeddedPack || fetchPack)();
  await waitForForeground();
  const {files, bytes} = manifest;
  if (expanded) {
    message.textContent = '正在展开游戏资源　' + (bytes / 1048576).toFixed(1) + ' MiB';
    progress.removeAttribute('value');
  }
  const expected = files.reduce((sum, entry) => sum + entry[1], 0);
  let content;
  try {
    content = expanded ? new Uint8Array(await expanded.arrayBuffer()) : await expandPack(body, bytes, expected, downloaded);
  } catch (error) {
    if (Module.embeddedPack) throw error;
    const retry = await OfflineGame?.retryPack(manifest, cached);
    if (!retry) throw error;
    content = await expandPack(retry, bytes, expected);
  }
  if (expected !== content.length)
    throw new Error('游戏资源不完整，请刷新重试。');
  await waitForForeground();
  const dirs = new Set();
  let offset = 0;
  for (const [path, size] of files) {
    const parent = '/' + path.slice(0, path.lastIndexOf('/'));
    if (!dirs.has(parent)) {
      fs.mkdirTree(parent);
      dirs.add(parent);
    }
    const file = content.subarray(offset, offset + size);
    fs.writeFile('/' + path, file, {canOwn:true});
    if (path === 'game/engines/default/data/font/wqy-microhei.ttc') {
      // Legacy font paths are part of the Lua and add-on API. Bind them in
      // memory to one independently sourced TTC. No symlinks in PhysFS.
      const aliases = [
        '10X20.FON', '8X13.FON', 'DroidSans-Bold.ttf', 'DroidSans.ttf', 'DroidSansMono.ttf',
        'DroidSerif-Bold.ttf', 'DroidSerif-BoldItalic.ttf', 'DroidSerif-Italic.ttf', 'DroidSerif.ttf',
        'FSEX300.ttf', 'INSULA__.ttf', 'SVBasicManual-Bold.ttf', 'SVBasicManual.ttf',
        'Salsa-Mono.ttf', 'Salsa-Regular.ttf', 'USENETA.ttf', 'USENET_.ttf', 'Vera.ttf',
        'VeraBd.ttf', 'VeraIt.ttf', 'VeraMoBd.ttf', 'VeraMono.ttf', 'square.ttf',
        'zh_hans/MaShanZheng-Regular.ttf', 'zh_hans/WenQuanYiMicroHei.ttf', 'zh_hans/WenQuanYiMicroHeiMono.ttf'
      ];
      fs.mkdirTree(parent + '/zh_hans');
      for (const alias of aliases) fs.writeFile(parent + '/' + alias, file, {canOwn:true});
    }
    offset += size;
  }
  addons.translationVersion = manifest.translation;
  fs.mkdirTree('/game/addons');
  fs.mkdirTree('/game/dlcs');
}

async function start() {
  if (panel.dataset.failed) return;
  // Acquire the profile before requesting the large asset pack. A second
  // tab should see a stable explanation even while the first is loading.
  await saves.open(Module);
  await waitForForeground();
  if (ended) return;
  // Only offer recovery after a successful read, before the engine can
  // change the working files. Never export a failed or partial restore.
  let displayLimit;
  try {
    const probe = document.createElement('canvas').getContext('webgl2');
    if (!probe) {
      throw new Error('无法启动 WebGL 2。请开启浏览器硬件加速，或更换支持 WebGL 2 的浏览器。');
    }
    if (desktop) displayLimit = Math.min(probe.getParameter(probe.MAX_TEXTURE_SIZE),
      probe.getParameter(probe.MAX_RENDERBUFFER_SIZE), ...probe.getParameter(probe.MAX_VIEWPORT_DIMS));
    await assets(Module.FS);
  } catch (error) {
    startupRecovery = true;
    if (/^[\u4e00-\u9fff]/.test(error.message)) throw error;
    console.error('Asset pack', error);
    throw new Error('游戏资源不完整或无法解压。请检查文件和连接后重试。');
  }
  if (ended) return;
  progress.value = 96;
  await addons.mount(Module.FS, item => { message.textContent = '正在加载扩展 · ' + item.name; });
  if (ended) return;
  music.archive = addons.music;
  effects.local = addons.effects;
  message.textContent = '正在启动游戏';
  await new Promise(resolve => setTimeout(resolve, 40));
  await waitForForeground();
  if (ended) return;
  desktop?.start(displayLimit);
  const result = Module.callMain(['--home', '/user', '--renderer=webgl2', '--flush-stdout']);
  if (result) throw new Error('引擎未能启动（' + result + '）');
  if (ended) return;
  fit();
  if (desktop) desktop.watch(fit);
  else new ResizeObserver(fit).observe(frame);
  new MutationObserver(fit).observe(canvas, {attributes:true, attributeFilter:['width', 'height']});
  running = true;
  document.body.classList.add('playing');
  saves.update(saves);
  panel.hidden = true;
  if (offlineState.dataset.updateReady) notifyPlayer(offlineState.dataset.updateReady, 6500);
  focusGame();
}

var Module = {
  canvas,
  shaderQuality:shaders.current.quality,
  shaderWeather:shaders.current.weather,
  shaderGamma:shaders.current.gamma,
  touch,
  touchWidth,
  touchScale,
  noInitialRun: true,
  print(text) {
    if (debug || /Lua Error:|\[COROUTINE\] error/.test(text)) console.log(text);
  },
  onRuntimeInitialized() { start().catch(error => endSession(error.message, true)); },
  onAbort(reason) {
    console.error('Engine aborted', reason);
    endSession(running ? '引擎已停止。请重新启动，读取上一次成功保存的进度。' :
      '无法启动 WebAssembly 引擎。请检查浏览器支持和 tome.wasm 文件后重试。', true);
  },
  onTextFocus: textFocus,
  onAddons(module, ids) {
    addons.loaded.set(module, new Set(ids.split('\n').filter(Boolean)));
    if (module === 'boot') queueMicrotask(() => addons.controls());
  },
  onTools() { queueMicrotask(showTools); },
  webSetting,
  onWebPanel(name) { queueMicrotask(() => openWebPanel(name)); },
  onDisplayOptions() { if (desktop) queueMicrotask(() => desktop.open()); },
  onDisplayPending(waiting) {
    if (!desktop) return;
    desktop.pending = waiting;
    desktop.update();
  },
  onEffect: (...args) => effects.play(...args),
  // Finish the Lua callback before starting a decoder in the same Wasm VM.
  onMusic: names => queueMicrotask(() => music.select(names.split('\n'))),
  onScene(next, inMenu) {
    if (scene === 0 && next !== 0) {
      // A previous character's timestamp cannot describe a new session.
      saves.lastSave = null;
      saves.update(saves);
    }
    scene = next;
    toolsInMenu = !!inMenu;
    controls();
  },
  onSaveState(saving, game) { saves.gameState(saving, game); },
  onSaveError() {
    saves.abort();
    endSession('游戏存档未通过校验，已停止写入。请重新启动，读取上一次成功保存的进度。', true);
  },
  onGameExit() {
    saves.flush();
    endSession('游戏已退出。', false);
  }
};
