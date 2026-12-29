'use strict';

// Offline installation is opt-in. Nothing is registered on first visit,
// and removal only targets this game's cache, never the user's IndexedDB.
const OfflineGame = (() => {
  if (document.documentElement.dataset.build !== 'site' || !globalThis.isSecureContext ||
      !/^https?:$/.test(location.protocol)) return;
  try {
    if (!navigator.serviceWorker || !globalThis.caches) return;
  } catch {
    // Some storage policies throw SecurityError on the getter itself.
    // The ordinary HTTP loader can still work in this context.
    return;
  }
  const section = document.getElementById('offline');
  const button = document.getElementById('cache-game');
  const status = document.getElementById('offline-state');
  const scope = new URL('./', location.href).href;
  const script = new URL('offline-worker.js', scope).href;
  const prefix = 'te4-web:' + scope + ':';
  const updates = document.getElementById('updates');
  const checkButton = document.getElementById('check-update');
  const message = document.getElementById('update-state');
  const revision = document.documentElement.dataset.revision;
  const recovering = () => !!document.querySelector('#archive.rescue');
  const standalone = matchMedia('(display-mode: standalone)').matches || navigator.standalone;
  const readyText = '新版本已准备好。保存后回到主菜单，关闭对话框即可自动更新。';
  const downloadText = '正在下载并校验新版本…';
  const failedText = '未能检查或下载更新，继续使用当前版本。请联网后重试。';
  const offlineText = '当前离线，恢复连接后会自动检查更新。';
  const repair = document.createElement('button');
  repair.textContent = '修复离线包';
  repair.hidden = true;
  button.before(repair);
  let warming = null;
  let registration, canSwitch, candidate, timer;
  let checking = false, switching = false, maintaining = false;
  let lastCheck = -Infinity, lastInput = 0;
  const watched = new WeakSet();

  const own = registration => registration.scope === scope &&
    [registration.installing, registration.waiting, registration.active].every(w => !w || w.scriptURL === script);

  function buttons() {
    const busy = maintaining || checking || switching || !!registration?.installing;
    button.disabled = repair.disabled = busy;
    if (checkButton) {
      checkButton.disabled = busy;
      checkButton.textContent = candidate ? '立即更新' : '检查更新';
    }
  }

  function show(installed, text) {
    section.hidden = false;
    status.textContent = text;
    button.textContent = installed ? '移除离线包' : '下载离线包';
    button.dataset.installed = String(installed);
    repair.hidden = true;
    buttons();
  }

  function check(worker, action = 'te4-check') {
    return new Promise(resolve => {
      const channel = new MessageChannel();
      const timeout = setTimeout(() => done(false), action.startsWith('te4-repair') ? 180000 : 8000);
      function done(complete) {
        clearTimeout(timeout);
        channel.port1.close();
        resolve(complete);
      }
      channel.port1.onmessage = event => done(action === 'te4-activate' ? event.data : event.data === true);
      try { worker.postMessage(action, [channel.port2]); }
      catch { done(false); }
    });
  }

  repair.onclick = async () => {
    maintaining = true;
    buttons();
    status.textContent = '正在修复离线包…';
    try {
      const reg = await navigator.serviceWorker.getRegistration(scope);
      if (reg?.active && own(reg) && await check(reg.active, 'te4-repair')) {
        await inspect();
        return;
      }
    } catch (error) {
      console.warn('Offline repair', error);
    } finally {
      maintaining = false;
      buttons();
    }
    status.textContent = '修复失败。请检查网络和可用空间，或移除后重新下载。';
  };

  function activated(worker) {
    return new Promise((resolve, reject) => {
      const check = () => {
        if (worker.state === 'activated') resolve();
        else if (worker.state === 'redundant') reject(new Error('Offline installation failed'));
        else return;
        worker.removeEventListener('statechange', check);
      };
      worker.addEventListener('statechange', check);
      check();
    });
  }

  function updateUI(text) {
    buttons();
    if (!updates) return;
    updates.hidden = false;
    document.getElementById('revision').textContent = revision;
    message.textContent = text === readyText && recovering() ?
      '新版本已准备好。可以先下载角色备份，再点击“立即更新”重新启动。' : text;
  }

  function schedule(delay = 1000) {
    clearTimeout(timer);
    if (candidate && canSwitch && !document.hidden && !switching) {
      timer = setTimeout(() => applyUpdate(false), delay);
    }
  }

  function ready(next) {
    if (candidate === next) return;
    candidate = next;
    status.dataset.updateReady = readyText;
    status.dispatchEvent(new Event('te4-update'));
    updateUI(readyText);
    schedule();
  }

  function forgetUpdate() {
    clearTimeout(timer);
    candidate = null;
    delete status.dataset.updateReady;
  }

  function observe(worker) {
    if (!worker || watched.has(worker)) return;
    watched.add(worker);
    const owner = registration;
    const changed = () => {
      if (!owner || owner !== registration) return;
      if (worker.state === 'installed') ready(worker);
      else if (worker.state === 'installing') updateUI(downloadText);
      else if (worker.state === 'redundant' && (!candidate || candidate === worker)) {
        forgetUpdate();
        updateUI(failedText);
      }
    };
    worker.addEventListener('statechange', changed);
    changed();
  }

  function watchRegistration(reg) {
    if (registration === reg) return;
    registration = reg;
    if (!reg) return;
    reg.addEventListener('updatefound', () => {
      if (reg === registration) observe(reg.installing);
    });
    observe(reg.waiting);
    observe(reg.installing);
  }

  // A home-screen shortcut without an offline installation still needs to
  // notice a release when the browser restores an existing document.
  async function latestPage() {
    const response = await fetch(new URL('index.html', scope), {
      cache:'no-store', mode:'same-origin', redirect:'error', signal:AbortSignal.timeout?.(12000)
    });
    const id = response.ok && (await response.text()).match(/data-revision="([a-f0-9]{10})"/)?.[1];
    if (!id) throw new Error('Missing web version');
    return id;
  }

  async function checkUpdate(manual = false, force = false) {
    if (section.hidden || document.hidden || checking || switching || maintaining) return;
    if (candidate) {
      if (manual) await applyUpdate(true);
      else schedule();
      return;
    }
    if (registration?.installing || (!registration && !manual && !standalone)) return;
    if (!navigator.onLine) {
      updateUI(offlineText);
      return;
    }
    if (!manual && !force && performance.now() - lastCheck < 15000) return;
    lastCheck = performance.now();
    checking = true;
    updateUI('正在检查更新…');
    let result = '已是最新版本。';
    try {
      if (registration) {
        await registration.update();
        observe(registration?.waiting);
        observe(registration?.installing);
      } else if (revision) {
        const next = await latestPage();
        if (next !== revision) ready(next);
      }
    } catch {
      result = failedText;
    } finally {
      checking = false;
      updateUI(candidate ? readyText : registration?.installing ? downloadText : result);
    }
  }

  async function applyUpdate(manual) {
    clearTimeout(timer);
    const target = candidate;
    if (!target || switching) return;
    const safe = () => !document.hidden && !maintaining && !checking &&
      !registration?.installing && canSwitch?.(manual) &&
      (manual || performance.now() - lastInput > 1500);
    if (!safe()) {
      if (recovering()) {
        updateUI(manual ? '请等待本地数据读写完成后再试。' : readyText);
        return;
      }
      if (manual) updateUI('请先保存并回到主菜单，等待存档或导入完成。');
      schedule();
      return;
    }
    switching = true;
    updateUI('正在切换版本…');
    let result = readyText, retry = 1000;
    try {
      if (typeof target === 'string') {
        // The player may have gone offline since the earlier check.
        if (!navigator.onLine) throw new Error('Offline');
        if (await latestPage() === revision) {
          forgetUpdate();
          result = '已是最新版本。';
          return;
        }
      } else if (target.state !== 'activated') {
        const waiting = () => candidate === target && registration?.waiting === target && own(registration);
        if (!waiting()) throw new Error('Update changed');
        // Storage can be evicted while the player finishes a run. Repair
        // only the waiting release, using its own integrity manifest.
        if (!await check(target)) {
          if (!navigator.onLine || !waiting()) throw new Error('Update unavailable');
          updateUI('正在修复并校验更新文件…');
          // The host might already be serving a newer release whose
          // files cannot match the evicted version's integrity manifest.
          await registration.update();
          if (!waiting() || registration.installing) {
            result = registration?.installing ? downloadText : candidate ? readyText : failedText;
            return;
          }
          if (!await check(target, 'te4-repair')) throw new Error('Update repair failed');
        }
        if (!waiting() || !safe()) return;
        const accepted = await check(target, 'te4-activate');
        if (accepted === 'other') {
          result = recovering() ? '请关闭其他游戏窗口，再点击“立即更新”。' : '请关闭其他游戏窗口，随后会自动更新。';
          retry = recovering() ? 0 : 5000;
          return;
        }
        if (!accepted) throw new Error('Update unavailable');
        await activated(target);
      }
      // Activation and network checks are asynchronous. The user may have
      // entered the game or started a save while either was in progress.
      if (candidate !== target || !safe()) return;
      if (typeof target !== 'string' && navigator.serviceWorker.controller !== target) return;
      forgetUpdate();
      location.reload();
    } catch {
      result = navigator.onLine ? '更新未完成，请联网重试，或保存并关闭所有游戏窗口后重新打开。' : offlineText;
      retry = 0;
    } finally {
      switching = false;
      updateUI(result);
      if (retry) schedule(retry);
    }
  }

  async function inspect(startup = false) {
    const reg = await navigator.serviceWorker.getRegistration(scope);
    if (reg && !own(reg)) return;
    watchRegistration(reg?.active ? reg : null);
    if (registration) {
      const complete = await check(registration.active);
      show(true, complete ? '离线包已就绪。可从同一网址重新打开，移除离线包会保留存档。' :
        '离线包不完整或无法确认。请联网修复后再离线游玩。');
      repair.hidden = complete;
    } else {
      show(false, '离线包会复用已缓存的素材。安装后可断网打开原网址。');
    }
    updateUI(candidate ? readyText : registration?.installing ? downloadText : '联网时可检查更新。');
    // A static host may briefly disagree about "/" and "/index.html".
    // Without a worker there is no pinned shell. Avoid a reload loop on a
    // stale navigation response and retry on resume, reconnect or request.
    if (startup && (registration || performance.getEntriesByType('navigation')[0]?.type !== 'reload')) {
      checkUpdate();
    }
  }

  if (checkButton) checkButton.onclick = () => checkUpdate(true);
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) clearTimeout(timer);
    else checkUpdate();
  });
  window.addEventListener('pageshow', event => {
    if (event.persisted) checkUpdate(false, true);
  });
  window.addEventListener('online', () => checkUpdate(false, true));
  for (const name of ['pointerdown','keydown']) {
    document.addEventListener(name, () => { lastInput = performance.now(); }, true);
  }

  function watch(callback) {
    canSwitch = callback;
    schedule();
  }

  button.onclick = async () => {
    maintaining = true;
    buttons();
    const remove = button.dataset.installed === 'true';
    status.textContent = remove ? '正在移除离线包…' : '正在下载并校验游戏文件，请保持页面打开。';
    try {
      const registration = await navigator.serviceWorker.getRegistration(scope);
      if (registration && !own(registration)) throw new Error('Scope in use');
      if (remove) {
        if (registration) await registration.unregister();
        watchRegistration(null);
        forgetUpdate();
        const names = (await caches.keys()).filter(name => name.startsWith(prefix));
        await Promise.all(names.map(AssetCache.discard));
        show(false, '离线包已移除，角色存档仍在。下次打开时需要连接站点。');
        updateUI('联网时可检查更新。');
      } else {
        await warming;
        const reg = await navigator.serviceWorker.register(script, {scope, updateViaCache:'none'});
        if (!reg.active) await activated(reg.installing || reg.waiting);
        await inspect();
      }
    } catch (error) {
      console.warn('Offline game', error);
      show(remove, remove ? '未能移除离线包，请重试。' : '下载或校验失败，请检查网络及可用空间后重试。');
    } finally {
      maintaining = false;
      buttons();
    }
  };
  inspect(true).catch(error => console.warn('Offline cache unavailable', error));

  // Use the same compressed bytes for ordinary repeat visits and offline
  // installation. Only the button registers a worker and caches the shell.
  async function onlinePack(manifest, report = () => {}) {
    if (!/^sha256-[A-Za-z0-9+/]{43}=$/.test(manifest.integrity)) return null;
    const pack = new AssetCache(scope, manifest.version, manifest.integrity);
    let controller;
    try {
      // Firefox can reject a no-store fetch while offline before our
      // worker sees it. Read the exact installed pack directly instead.
      // Leave misses, repairs and cache retirement to the owning worker.
      controller = navigator.serviceWorker.controller;
      if (controller && controller.scriptURL !== script) return null;
      if (!controller && await navigator.serviceWorker.getRegistration(scope)) return null;
      const response = await pack.lookup();
      if (response?.body) return {body:response.body, cached:controller ? undefined : pack};
    } catch {
      // A browser can allow IndexedDB but block Cache Storage.
      return null;
    }
    if (controller) {
      const body = await retryPack(manifest);
      return body ? {body} : null;
    }
    const blob = await pack.download(manifest.bytes, report).catch(() => null);
    if (!blob) throw new Error('游戏资源不完整或下载失败，请检查连接后刷新重试。');
    const response = new Response(blob, {headers:{
      'Content-Type':'application/octet-stream', 'Content-Length':String(blob.size)
    }});
    warming = pack.remember(response).catch(error => console.warn('Optional pack cache', error));
    return {body:blob.stream(), downloaded:true};
  }
  // A cache entry may still exist even though its stream is unreadable.
  // A page controlled by the game worker would fetch the same bad entry
  // on every reload. Ask the owner to verify and replace it from the network.
  async function retryPack(manifest, cached) {
    const worker = navigator.serviceWorker.controller;
    if (worker) {
      if (worker.scriptURL !== script) return;
      if (!await check(worker, 'te4-repair-pack')) {
        show(true, '离线素材无法读取。请连接原站点修复，移除离线包也会保留存档。');
        repair.hidden = false;
        throw new Error('无法修复离线游戏资源。请连接原站点并检查可用空间后重试。');
      }
      const pack = new AssetCache(scope, manifest.version, manifest.integrity);
      if (!repair.hidden) await inspect().catch(error => console.warn('Offline cache unavailable', error));
      return (await pack.lookup())?.body;
    }
    if (!cached) return;
    await AssetCache.discard(cached.name);
    const retry = await onlinePack(manifest);
    if (!retry?.cached) return retry?.body;
  }
  return {onlinePack, retryPack, watch};
})();
