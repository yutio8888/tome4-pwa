'use strict';

// Installing an app and caching its data are independent choices. Never
// register a service worker, download a pack or prompt on the player's behalf.
(() => {
  if (document.documentElement.dataset.build !== 'site' || !globalThis.isSecureContext ||
      !/^https?:$/.test(location.protocol) || window.top !== window) return;
  const standalone = matchMedia('(display-mode: standalone)');
  if (standalone.matches || navigator.standalone) return;

  const button = document.getElementById('install');
  const dialog = document.getElementById('install-dialog');
  const title = document.getElementById('install-title');
  const steps = document.getElementById('install-steps');
  const action = document.getElementById('install-now');
  const apple = /iPad|iPhone|iPod/.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  const android = /Android/.test(navigator.userAgent);
  const mobile = apple || android;
  const instructions = apple ?
    '在 Safari 中点“分享”，选择“添加到主屏幕”。如有“作为网页 App 打开”开关，请打开后点“添加”。' :
    android ? '在 Chrome 右上角点 ⋮，选择“添加到主屏幕”或“安装应用”，再按系统提示确认。' :
    '在浏览器地址栏或菜单中选择“安装 ToME4”。若没有该选项，可用 Chrome 或 Edge 打开此页。';
  let pending = null, installed = false;

  function showSteps() {
    action.hidden = !pending;
    steps.textContent = pending ?
      '点击下方按钮，在系统提示中确认安装。安装后可从' +
        (mobile ? '主屏幕' : '应用列表') + '直接打开游戏。' : instructions;
  }
  function complete() {
    installed = true;
    pending = null;
    button.hidden = action.hidden = true;
    title.textContent = '已安装 ToME4';
    steps.textContent = '请先保存当前进度并关闭游戏标签页，再从应用图标打开。';
  }

  if (!mobile) title.textContent = '安装到桌面';
  button.hidden = false;
  showSteps();
  button.onclick = () => {
    document.getElementById('app-symbol').src = 'icon-192.png';
    dialog.showModal();
  };
  window.addEventListener('beforeinstallprompt', event => {
    if (installed || typeof event.prompt !== 'function') return;
    event.preventDefault();
    pending = event;
    showSteps();
  });
  window.addEventListener('appinstalled', complete);
  standalone.addEventListener('change', event => { if (event.matches) complete(); });

  action.onclick = async () => {
    if (!pending) return;
    // A prompt can be used only once, within a user activation.
    const event = pending;
    pending = null;
    action.disabled = true;
    try {
      const response = await event.prompt();
      const choice = response || await event.userChoice;
      if (installed) return;
      if (choice?.outcome === 'accepted') {
        action.hidden = true;
        steps.textContent = '已确认安装，请等待系统完成。切换窗口前请保存当前进度。';
      } else showSteps();
    } catch {
      if (!installed) showSteps();
    } finally {
      action.disabled = false;
    }
  };
})();
