#!/usr/bin/env node
'use strict';
// Run the real site in a fresh origin accessed over loopback. Do not read
// existing tabs, device files, browser debugging ports or personal saves.
const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const {randomUUID} = require('node:crypto');
const {execFileSync,spawn} = require('node:child_process');
const {once} = require('node:events');
const {requestedRate, verifyRate} = require('./cadence.cjs');
const android = process.argv.includes('--android');
const background = process.argv.includes('--background');
const firefox = process.argv.includes('--firefox');
const rate = requestedRate();
const dir = path.resolve(__dirname, '../../build/web');
const fixture = process.argv.includes('--town') ? 'campaign/town.te4web' : 'chromium/derth.te4web';
const save = path.join(dir, 'tests', fixture);
const report = path.join(dir, 'tests', rate ? 'firefox-' + rate + 'hz-device' :
  android ? 'android-device' : firefox ? 'firefox-device' : 'chromium-device');
const adb = (...args) => execFileSync('adb', ['-d', ...args], {encoding:'utf8',timeout:15000}).trim();
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

function ready() {
  if (!/mWakefulness=Awake/.test(adb('shell','dumpsys','power')) ||
      /\bshowing=true\b/.test(adb('shell','dumpsys','window','policy'))) {
    throw new Error('Android screen is off or locked. Unlock it on the phone before starting.');
  }
}

// Aggregate Chrome package PSS can include other tabs. Never inspect those
// tabs or treat this value as the game's private heap.
function memory() {
  const summary = adb('shell', 'dumpsys meminfo --package com.android.chrome | grep "TOTAL PSS"');
  const values = [...summary.matchAll(/TOTAL PSS:\s*([\d,]+)/g)].map(m => +m[1].replaceAll(',', ''));
  return values.length ? Math.round(values.reduce((n,v)=>n+v,0)/1024) : null;
}

async function run() {
  if (android && firefox) throw new Error('--android requires Chrome.');
  if (rate && !(firefox && background)) throw new Error('--raf requires --firefox --background.');
  if (!fs.existsSync(save)) throw new Error('Missing ' + fixture +
    '. Run web/tests/smoke.cjs chromium --cadence to create a disposable QA save and omit --town.');
  if (android) ready();
  fs.mkdirSync(report, {recursive:true});
  const log = path.join(report,'session.jsonl');
  fs.writeFileSync(log, '');
  let stationary;
  const record = data => {
    if (data.stage === 'stationary') stationary = data;
    console.log(JSON.stringify(data));
    fs.appendFileSync(log, JSON.stringify(data)+'\n');
  };
  let browser, native, profile, port, timer, bgStarted = false;
  const key = '/' + randomUUID() + '/';
  const template = fs.readFileSync(path.join(__dirname,'device.html'),'utf8')
    .replace('<body>', background ? (android ? '<body data-background="android">' : '<body data-background="tab">') : '<body>');
  const types = {'.wasm':'application/wasm','.js':'text/javascript','.css':'text/css',
    '.json':'application/json','.png':'image/png','.html':'text/html; charset=utf-8','.txt':'text/plain'};
  const cycle = async () => {
    ready();
    adb('shell','am start -a android.intent.action.MAIN -c android.intent.category.HOME');
    await pause(3000);
    ready();
    adb('shell','am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p com.android.chrome');
  };
  let finish;
  const done = new Promise(resolve => { finish = resolve; });
  const server = http.createServer((req,res) => {
    const url = new URL(req.url,'http://127.0.0.1');
    const target = url.pathname.slice(key.length);
    const fail = () => { res.writeHead(404);res.end(); };
    if (!url.pathname.startsWith(key)) return fail();
    res.setHeader('Cache-Control','no-store');
    if (req.method === 'POST' && target === 'events') {
      if (req.headers.origin !== 'http://127.0.0.1:'+port ||
          !req.headers['content-length'] || +req.headers['content-length'] > 4096) return fail();
      let text = '';
      req.on('data', data => { text += data; });
      req.on('end', () => {
        let event;
        try { event = JSON.parse(text); } catch { return fail(); }
        if (!event || typeof event.stage !== 'string') return fail();
        if (android && ['start','first','saved','foreground','restored'].includes(event.stage)) {
          try { event.chromePssMiB = memory(); } catch { event.chromePssMiB = null; }
        }
        record(event);
        res.writeHead(200);
        res.end('ok');
        if (event.stage === 'done') finish(event.failure);
        if (android && background && event.stage === 'background' && !bgStarted) {
          bgStarted = true;
          cycle().catch(e => record({stage:'background-error',message:e.message}));
        }
      });
      return;
    }
    if (req.method !== 'GET') return fail();
    if (!target) {
      res.writeHead(200, {'Content-Type':'text/html; charset=utf-8'});
      return res.end(template);
    }
    if (target === 'background' && background && !android) {
      res.writeHead(200, {'Content-Type':'text/html; charset=utf-8'});
      return res.end('<!doctype html><title>切换测试</title><script>setTimeout(() => close(), 1800)</script>');
    }
    let file;
    if (target === 'fixture') file = save;
    else if (/^game\/(?:[a-zA-Z0-9_-]+\.[a-z]+)?$/.test(target)) {
      file = path.join(dir,'site',target.slice(5) || 'index.html');
    }
    if (!file || !fs.existsSync(file) || fs.lstatSync(file).isSymbolicLink()) return fail();
    res.writeHead(200, {'Content-Type':types[path.extname(file)]||'application/octet-stream',
      'Content-Length':fs.statSync(file).size});
    fs.createReadStream(file).pipe(res);
  });
  try {
    await new Promise((resolve,reject) => server.once('error',reject).listen(0,'127.0.0.1',resolve));
    const local = server.address().port;
    port = android ? Number(adb('reverse','--no-rebind','tcp:0','tcp:'+local)) : local;
    if (!Number.isInteger(port) || !port) throw new Error('No reverse port');
    const url = 'http://127.0.0.1:'+port+key;
    if (android) {
      record({stage:'device',model:adb('shell','getprop','ro.product.model'),
        android:adb('shell','getprop','ro.build.version.release')});
      adb('shell','am','start','-a','android.intent.action.VIEW','-c','android.intent.category.BROWSABLE',
        '-p','com.android.chrome','--ez','create_new_tab','true','-d',url);
    } else if (background) {
      // Playwright emulates focus even in background tabs. Launch its full
      // browser binary directly so the visibility transition is genuine.
      profile = fs.mkdtempSync(path.join(report, 'profile-'));
      if (firefox) {
        // Patched Firefox builds for automation can force all tabs visible
        // even without a driver. This check needs normal tab behaviour.
        const preferences = [
          'user_pref("browser.shell.checkDefaultBrowser", false);',
          'user_pref("browser.translations.automaticallyPopup", false);',
          'user_pref("browser.translations.enable", false);',
          'user_pref("datareporting.policy.dataSubmissionEnabled", false);',
          'user_pref("browser.startup.firstrunSkipsHomepage", false);',
          'user_pref("startup.homepage_welcome_url", "about:blank");',
          'user_pref("startup.homepage_welcome_url.additional", "");',
          'user_pref("browser.startup.homepage_override.mstone", "ignore");',
          'user_pref("dom.disable_open_during_load", false);',
          'user_pref("browser.link.open_newwindow", 3);',
          'user_pref("browser.link.open_newwindow.restriction", 0);',
          'user_pref("browser.tabs.loadDivertedInBackground", false);',
          'user_pref("browser.tabs.loadInBackground", false);',
          'user_pref("webgl.force-enabled", true);',
          'user_pref("gfx.webrender.software", true);'
        ];
        // Ask the browser's own refresh driver for this cadence. Never
        // replace JS clocks, change the user's profile or switch displays.
        if (rate) {
          preferences.push('user_pref("layout.frame_rate", ' + rate + ');');
          record({stage:'requested', rafHz:rate});
        }
        fs.writeFileSync(path.join(profile,'user.js'), preferences.join('\n'));
        native = spawn(process.env.WEB_DEVICE_FIREFOX || 'firefox', ['--no-remote',
          '--profile',profile,'--width','960','--height','590',url],
          {env:{...process.env,MOZ_ENABLE_WAYLAND:'0',GDK_BACKEND:'x11'},stdio:'ignore'});
      } else {
        const {chromium} = require('playwright');
        native = spawn(chromium.executablePath(), ['--user-data-dir='+profile, '--no-first-run',
          '--no-default-browser-check','--disable-background-networking','--disable-sync',
          '--disable-component-update','--disable-popup-blocking','--window-size=960,590',
          '--force-device-scale-factor=1','--ozone-platform=x11',
          '--enable-unsafe-swiftshader','--use-angle=swiftshader',url], {stdio:'ignore'});
      }
      native.once('error', error => finish(error.message));
      native.once('exit', () => finish('Test browser exited before the benchmark completed'));
    } else {
      const {launch} = require('./driver.cjs');
      browser = await launch(firefox ? 'firefox' : 'chromium');
      const page = await browser.newPage({viewport:{width:900,height:440},isMobile:!firefox,hasTouch:true});
      page.on('pageerror', e => console.error(e));
      await page.goto(url);
    }
    timer = setTimeout(() => finish('Benchmark timed out'), 150000);
    const failure = await done;
    if (failure) throw new Error(failure);
    verifyRate(rate, stationary?.rafHz);
    await pause(350);
  } finally {
    clearTimeout(timer);
    await browser?.close();
    if (native?.pid && native.exitCode === null && !native.signalCode) {
      const closed = once(native, 'exit');
      native.kill();
      await closed;
      // Allow the isolated browser's network process to finish its writes.
      await pause(500);
    }
    if (profile) fs.rmSync(profile, {recursive:true,force:true,maxRetries:3});
    server.close();
    server.closeAllConnections();
    if (android && Number.isInteger(port) && port > 0) adb('reverse','--remove','tcp:'+port);
  }
}
run().catch(error => { console.error(error.message);process.exitCode = 1; });
