#!/usr/bin/env node
'use strict';
// Start with only the ZIP and its own launcher in a new directory.
// Exercise the user-facing URL, with no debug flags or test assets.
const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {root, servePackage, launch} = require('./driver.cjs');

async function run(name) {
  const out = path.join(root, 'build/web/tests', name + '-zip');
  fs.mkdirSync(out, {recursive:true});
  const zip = path.join(root, 'build/web/ToME4-1.7.6-OpenArt-site.zip');
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'ToME4 离线试玩 '));
  let server, browser, page;
  const log = fs.createWriteStream(path.join(out, 'server.log'));
  try {
    execFileSync('python3', ['-B', '-m', 'zipfile', '-e', zip, folder]);
    server = servePackage(folder, log);
    const url = await server.url;
    browser = await launch(name);
    const errors = [];
    page = await browser.newPage({viewport:{width:1180,height:720}});
    page.on('pageerror', error => errors.push(error.message));
    page.on('response', response => {
      if (response.status() >= 400) errors.push(response.url());
    });
    await page.route('**/*', route => {
      const request = route.request().url();
      if (request.startsWith(url) || /^(data|blob):/.test(request)) return route.continue();
      errors.push('External request: ' + request);
      return route.abort();
    });
    const fitted = async fullscreen => {
      await page.waitForFunction(full => {
        const outer = document.querySelector('main').getBoundingClientRect();
        const rect = canvas.getBoundingClientRect();
        const scale = Math.min(outer.width / canvas.width, outer.height / canvas.height);
        return Boolean(document.fullscreenElement) === full &&
          document.activeElement === canvas && rect.width > 300 && rect.height > 150 &&
          Math.abs(rect.width - canvas.width * scale) <= 1 &&
          Math.abs(rect.height - canvas.height * scale) <= 1 &&
          Math.abs(rect.x - outer.x - (outer.width - rect.width) / 2) <= 1 &&
          Math.abs(rect.y - outer.y - (outer.height - rect.height) / 2) <= 1;
      }, fullscreen, {timeout:10000});
    };
    const boot = async (suffix, mobile) => {
      await page.goto(url + suffix);
      await page.waitForFunction(() => running && scene === 0 && !saves.pending);
      assert.equal(await page.evaluate(() => touch), mobile);
      assert.equal(await page.locator('header').isVisible(), !mobile);
      assert.equal(await page.locator('#tool-open').isVisible(), mobile);
      assert.equal(await page.locator('#save').isDisabled(), true);
      await fitted(false);
      if (mobile) await page.locator('#tool-open').click();
      assert.equal(await page.locator('#back').isVisible(), mobile);
      await page.locator('#help').click();
      assert.ok(!await page.locator('#tools').isVisible());
      assert.equal(await page.locator('dl.keyboard-guide').isVisible(), !mobile);
      assert.equal(await page.locator('.touch-guide').isVisible(), mobile);
      await page.locator('#guide .close').click();
      await fitted(false);
      const screenshot = !suffix ? 'menu.png' : mobile ? 'touch.png' : 'compact.png';
      await page.screenshot({path:path.join(out, screenshot)});
    };
    await boot('', false);
    const checkProtection = async () => {
      // Model all browser decisions in this test profile, including a page
      // on which persistent storage cannot be queried or requested.
      await page.evaluate(() => {
        window.requests = 0;
        window.granted = false;
        const storage = navigator.storage;
        Object.defineProperty(storage, 'persisted', {configurable:true, value:async () => granted});
        Object.defineProperty(storage, 'persist', {configurable:true, value:async () => {
          requests++;
          return granted = requests > 1;
        }});
      });
      await page.locator('#files').click();
      await page.waitForSelector('#protect:enabled');
      assert.equal(await page.evaluate(() => requests), 0);
      await page.locator('#protect').click();
      await page.waitForFunction(() => document.querySelector('#protection-state').textContent.includes('未批准'));
      await page.locator('#protect').click();
      await page.waitForSelector('#protection-state.protected');
      await page.locator('#archive .close').click();
      await page.locator('#files').click();
      await page.waitForSelector('#protection-state.protected');
      assert.equal(await page.evaluate(() => requests), 2);
      assert.ok(await page.locator('#protect').isHidden());
      await page.screenshot({path:path.join(out, 'protected.png')});
      await page.locator('#archive .close').click();
      await page.evaluate(() => {
        Object.defineProperty(navigator.storage, 'persisted', {value:undefined});
      });
      await page.locator('#files').click();
      await page.waitForFunction(() => document.querySelector('#protection-state').textContent.includes('未提供'));
      assert.ok(await page.locator('#protect').isHidden());
      await page.locator('#archive .close').click();
      console.log(name, 'PASS user-initiated storage protection, denial, grant and unsupported status');
    };
    await checkProtection();
    if (await page.locator('#full').isVisible()) {
      await page.locator('#full').click();
      await fitted(true);
      await page.screenshot({path:path.join(out, 'fullscreen.png')});
      await page.locator('#exit-full').click();
      await fitted(false);
      console.log(name, 'PASS fullscreen, restore focus and scale');
    }
    await page.setViewportSize({width:844,height:390});
    await boot('?touch=1', true);
    if (await page.evaluate(() => document.fullscreenEnabled)) {
      await page.locator('#tool-open').click();
      await page.locator('#full').click();
      await fitted(true);
      assert.ok(await page.locator('#exit-full').isHidden());
      await page.locator('#tool-open').click();
      assert.equal(await page.locator('#full').getAttribute('aria-label'), '退出全屏');
      await page.locator('#files').click();
      assert.ok(await page.locator('#archive').isVisible());
      await page.locator('#archive .close').click();
      await page.locator('#tool-open').click();
      await page.locator('#full').click();
      await fitted(false);
      console.log(name, 'PASS touch tools, archive and exit in fullscreen');
    }
    await boot('?touch=0', false);
    assert.deepEqual(errors, []);
    console.log(name, 'PASS standalone ZIP launcher, regular URL, guide and touch override');
  } catch (error) {
    await page?.screenshot({path:path.join(out, 'failure.png')}).catch(() => {});
    throw error;
  } finally {
    await browser?.close();
    await server?.close();
    log.end();
    fs.rmSync(folder, {recursive:true, force:true});
  }
}

run(process.argv[2] || 'chromium').catch(error => { console.error(error); process.exitCode = 1; });
