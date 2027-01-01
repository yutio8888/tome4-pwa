#!/usr/bin/env node
'use strict';

// Test an unpacked Pages project under an arbitrary prefix or a deployed
// site in an isolated browser. Do not install anything on the host OS.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {execFileSync} = require('node:child_process');
const {root, serveStatic, deployedUrl, launchPersistent, openTools} = require('./driver.cjs');

async function checkTools(page) {
  const original = page.viewportSize();
  assert.ok(!await page.locator('header').isVisible());
  await openTools(page);
  await page.waitForSelector('#tools[open]');
  for (const width of [320, 371, 390, 400, 447, 501, 601, 721, 884, 1024]) {
    await page.setViewportSize({width, height:width >= 447 ? 320 : 800});
    const fits = await page.evaluate(()=>{
      const dialog = document.querySelector('#tools');
      const state = dialog.querySelector('#state');
      const type = dialog.querySelector('#type'), retry = dialog.querySelector('#retry');
      const music = dialog.querySelector('#music'), close = dialog.querySelector('.close');
      const saved = [state.textContent, type.hidden, retry.hidden, music.hidden];
      try {
        for (const withMusic of [false,true]) for (const editing of [false,true]) {
          music.hidden = !withMusic;
          type.hidden = !editing;
          for (const failure of [false,true]) {
            retry.hidden = !failure;
            state.textContent = failure ? '写入失败' : '已保存 20:08:39';
            const items = [...dialog.querySelectorAll('button:not([hidden])')];
            if (dialog.scrollWidth > dialog.clientWidth || dialog.scrollHeight > dialog.clientHeight ||
                (failure && retry.getBoundingClientRect().top < close.getBoundingClientRect().bottom) ||
                items.some(b => b.clientWidth < 42 || b.clientHeight < 38 || b.scrollWidth > b.clientWidth) ||
                !dialog.querySelector('#install span').clientWidth) return false;
          }
        }
        return true;
      } finally { [state.textContent, type.hidden, retry.hidden, music.hidden] = saved; }
    });
    assert.ok(fits,'Tool dialog overflow at '+width+'px');
  }
  await page.setViewportSize(original);
  await page.locator('#tools .close').tap();
  await page.waitForFunction(()=>document.activeElement === canvas);
}

async function run() {
  const remote = deployedUrl(false);
  const dist = path.join(root, 'build/web');
  const out = path.join(dist, 'tests', remote ? 'deployed-pwa' : 'pages-pwa');
  fs.mkdirSync(out, {recursive:true});
  const tmp = fs.mkdtempSync(path.join(out, 'test-'));
  let server, context, page;
  try {
    let url = remote;
    if (!url) {
      const project = 'my-adventure';
      const web = path.join(tmp,'web');
      fs.mkdirSync(web);
      fs.writeFileSync(path.join(web,'index.html'), 'Outside game scope');
      execFileSync('python3',['-B','-m','zipfile','-e',path.join(dist, 'ToME4-1.7.6-OpenArt-pages.zip'),
        path.join(web,project)]);
      assert.ok(fs.existsSync(path.join(web,project,'.nojekyll')));
      server = serveStatic(web);
      url = await server.url + project + '/';
    }
    const openBrowser = offline => launchPersistent('chromium', tmp, {
      headless:true, hasTouch:true, isMobile:true, offline, viewport:{width:884,height:430},
      userAgent:'Mozilla/5.0 (Linux; Android 15; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/146.0.0.0 Mobile Safari/537.36',
      args:['--no-default-browser-check','--no-first-run','--disable-background-networking',
        '--enable-unsafe-swiftshader','--use-angle=swiftshader']
    });
    const failures = [], requested = [];
    const watchPage = () => {
      page = context.pages()[0];
      page.on('pageerror', e=>failures.push(e.message));
      page.on('request', r=>requested.push(r.url()));
      page.on('response', r=>{ if (r.status() >= 400) failures.push(r.url()+' '+r.status()); });
      page.setDefaultTimeout(remote ? 120000 : 25000);
    };
    context = await openBrowser(false);
    watchPage();
    const cdp = await context.newCDPSession(page);
    const capture = name => page.screenshot({path:path.join(out,name+'.png')});
    await page.addInitScript(()=>{
      window.nativePrompt = false;
      addEventListener('beforeinstallprompt', e=>{if (e.isTrusted) window.nativePrompt = true;});
    });
    await page.goto(url+'?touch=1&debug=1');
    await page.waitForFunction(()=>running && scene===0);
    const app = await cdp.send('Page.getAppManifest');
    const {installabilityErrors} = await cdp.send('Page.getInstallabilityErrors');
    const manifest = JSON.parse(app.data);
    const start = new URL(manifest.start_url,app.url).href;
    const scope = new URL(manifest.scope,app.url).href;
    const check = {manifest:app.url, start, scope, errors:app.errors, installabilityErrors,
      nativePrompt:await page.evaluate(()=>window.nativePrompt)};
    console.log(check);
    fs.writeFileSync(path.join(out,'checks.json'),JSON.stringify(check,null,2)+'\n');
    assert.equal(app.url,url+'manifest.webmanifest');
    assert.deepEqual(app.errors.filter(e=>e.critical),[]);
    assert.deepEqual(installabilityErrors,[]);
    assert.equal(start,url);
    assert.equal(scope,url);
    assert.equal(manifest.display,'standalone');
    assert.equal(manifest.short_name,'ToME4');
    const sizes = await page.evaluate(async icons=>{
      const list = icons.map(icon=>icon.src).concat(document.querySelector('link[rel="apple-touch-icon"]').href);
      return Promise.all(list.map(async src=>{
        const img = new Image();
        img.src=src;
        await img.decode();
        return [img.naturalWidth,img.naturalHeight];
      }));
    },manifest.icons);
    assert.deepEqual(sizes,[[192,192],[512,512],[512,512],[180,180]]);
    if (!remote) await checkTools(page);
    await capture('01-menu');
    await openTools(page);
    await page.locator('#install').tap();
    await page.waitForSelector('#install-dialog:visible');
    assert.equal(await page.locator('#install-title').textContent(), '添加到主屏幕');
    await page.evaluate(()=>document.querySelector('#app-symbol').decode());
    await capture('02-install');
    assert.equal(await page.evaluate(async()=> (await navigator.serviceWorker.getRegistrations()).length),0);

    // Exercise the one-shot prompt handler with an in-page test event only.
    // The real Chromium prompt must not be triggered by this test.
    await page.evaluate(()=>{
      window.prompts = 0;
      window.fakePrompt = outcome => {
        const e=new Event('beforeinstallprompt',{cancelable:true});
        e.prompt=async()=>{window.prompts++;return {outcome};};
        dispatchEvent(e);
      };
      fakePrompt('dismissed');
    });
    assert.equal(await page.evaluate(()=>prompts),0);
    await page.locator('#install-now').tap();
    await page.waitForSelector('#install-now',{state:'hidden'});
    assert.match(await page.locator('#install-steps').textContent(),/Chrome.*添加到主屏幕/);
    assert.equal(await page.evaluate(()=>prompts),1);
    await page.evaluate(()=>fakePrompt('accepted'));
    await page.locator('#install-now').tap();
    await page.evaluate(()=>dispatchEvent(new Event('appinstalled')));
    assert.ok(await page.locator('#install').evaluate(b=>b.hidden));
    assert.equal(await page.evaluate(()=>prompts),2);
    await page.locator('#install-dialog .close').tap();
    await page.waitForFunction(()=>document.activeElement.id==='canvas');
    assert.equal(await page.evaluate(async()=> (await navigator.serviceWorker.getRegistrations()).length),0);
    assert.equal(requested.filter(r=>r.endsWith('.tar.gz')).length,0);
    await openTools(page);
    await page.locator('#files').tap();
    const revision = await page.locator('#revision').textContent();
    assert.match(revision, /^[0-9a-f]{10}$/);
    await page.locator('#check-update').tap();
    await page.waitForFunction(() => document.querySelector('#update-state').textContent.includes('最新版本'));
    assert.equal(await page.evaluate(async()=> (await navigator.serviceWorker.getRegistrations()).length),0);
    await page.locator('#cache-game').tap();
    await page.waitForFunction(()=>navigator.serviceWorker.controller &&
      document.getElementById('cache-game').dataset.installed==='true');
    assert.equal(await page.evaluate(async()=> (await navigator.serviceWorker.getRegistration()).scope),url);
    assert.equal(await page.evaluate(async()=> Boolean(await navigator.serviceWorker.getRegistration('/'))),false);
    const cached=await page.evaluate(async()=>{
      const keys=[];
      for(const name of await caches.keys()){
        const c=await caches.open(name);
        for(const req of await c.keys())keys.push(req.url);
      }
      return keys;
    });
    assert.ok(cached.every(key=>key.startsWith(url) && !key.endsWith('.tar.gz')));
    assert.equal(cached.filter(key=>key.startsWith(url+'assets.bin?')).length,1);
    for (const file of ['manifest.webmanifest','install.js','addons.js','addon-manager.js',
      'music-stream.js','music-worker.js','music-worklet.js','apple-touch-icon.png',...manifest.icons.map(i=>i.src)])
      assert.ok(cached.includes(url+file),file);
    await capture('03-offline');
    if (process.argv.includes('--music')) {
      const sample = require('./music.cjs').fixture('tome-music.team', false);
      await page.evaluate(async bytes => {
        addons.selected = [new File([bytes], 'tome-music.team')];
        await addons.install();
      }, new Uint8Array(sample.buffer));
    }
    // Only the on-disk profile survives. Start a new browser without
    // connectivity, even when testing the production HTTPS site.
    await page.goto('about:blank');
    await context.close();
    if (server) {
      await server.close();
      await assert.rejects(fetch(start),'Local server still reachable');
    }
    context = await openBrowser(true);
    watchPage();
    // Exercise the manual instructions on a browser without prompt support.
    // This checks the UI only, not installation by iOS.
    await page.addInitScript(()=>{
      Object.defineProperty(navigator,'userAgent',{value:'Mozilla/5.0 (iPhone) Mobile Safari'});
      addEventListener('beforeinstallprompt', event => {
        event.preventDefault();
        event.stopImmediatePropagation();
      }, true);
    });
    await page.setViewportSize({width:390,height:844});
    const cold = await page.goto(start);
    assert.ok(cold.fromServiceWorker());
    await page.waitForFunction(()=>running && scene===0);
    await page.waitForFunction(() => document.querySelector('#update-state').textContent.includes('当前离线'));
    assert.equal(await page.locator('#revision').textContent(), revision);
    await openTools(page);
    await page.locator('#install').tap();
    assert.match(await page.locator('#install-steps').textContent(),/Safari.*添加到主屏幕/);
    assert.ok(await page.locator('#install-now').isHidden());
    await page.evaluate(()=>document.querySelector('#app-symbol').decode());
    await capture('04-manual');
    await page.goto('about:blank');
    await page.setViewportSize({width:884,height:430});
    await page.addInitScript(()=>Object.defineProperty(navigator,'standalone',{value:true}));
    const launch = await page.goto(start);
    assert.ok(launch.fromServiceWorker());
    await page.waitForFunction(()=>running && scene===0);
    assert.ok(await page.locator('#install').evaluate(b=>b.hidden));
    // A fresh renderer can transiently report online. Verify the network
    // is actually unreachable using a URL that isn't in the offline shell.
    assert.equal(await page.evaluate(async()=>{
      try { await fetch('./offline-worker.js', {cache:'no-store'}); return true; }
      catch { return false; }
    }),false);
    await capture('05-relaunch');
    if (process.argv.includes('--music')) {
      await openTools(page);
      await page.locator('#music').tap();
      await page.waitForFunction(() => music.error || music.playing.size);
      assert.ok(await page.evaluate(() => music.worker && !music.error && music.playing.size === 1));
      await page.evaluate(() => {
        window.meter = music.context.createAnalyser();
        music.output.connect(meter);
      });
      await page.waitForFunction(() => {
        const data = new Float32Array(meter.fftSize);
        meter.getFloatTimeDomainData(data);
        return data.some(value => Math.abs(value) > .00001);
      });
      console.log('PASS offline music worker, worklet and local compressed track');
    }
    assert.deepEqual(failures,[]);
    check.coldOfflineStart = true;
    check.cachedUrls = cached.length;
    fs.writeFileSync(path.join(out,'checks.json'),JSON.stringify(check,null,2)+'\n');
    console.log('PWA PASS • installability, prompt states, scoped cache and offline browser restart');
  } catch (error) {
    await page?.screenshot({path:path.join(out,'failure.png'),timeout:3000}).catch(()=>{});
    throw error;
  } finally {
    await context?.close();
    await server?.close();
    fs.rmSync(tmp,{recursive:true,force:true,maxRetries:3});
  }
}
run().catch(e=>{console.error(e);process.exitCode=1;});
