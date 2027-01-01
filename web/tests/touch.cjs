#!/usr/bin/env node
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {pathToFileURL} = require('node:url');
const {root, serve, launch, deployedUrl, openTools:openBrowserTools} = require('./driver.cjs');

async function run() {
  const file = process.argv.includes('--standalone');
  const deployed = deployedUrl(file);
  const alchemist = process.argv.includes('--alchemist');
  const pinch = process.argv.includes('--pinch');
  const vault = process.argv.includes('--vault');
  const eidolon = process.argv.includes('--eidolon');
  const unlocks = process.argv.includes('--unlocks');
  assert.ok(!unlocks || !(alchemist || pinch || vault || eidolon), '--unlocks needs a fresh character');
  assert.ok(!eidolon || (!alchemist && !vault), '--eidolon uses a new Cornac berserker');
  const scenario = unlocks ? 'birth-unlocks' : pinch ? 'pinch' : eidolon ? 'eidolon' : vault ? 'vault' : alchemist ? 'alchemist' : 'touch';
  const out = path.join(root, 'build/web/tests', (deployed ? 'deployed-' : '') + scenario + (file ? '-file' : ''));
  fs.mkdirSync(out, {recursive:true});
  const log = fs.createWriteStream(path.join(out, 'session.log'));
  const server = file || deployed ? null : serve(process.env.WEB_SITE, log);
  const lines = [], errors = [];
  let browser, page;
  try {
    const url = file ? pathToFileURL(path.join(root, 'build/web/ToME4-1.7.6-OpenArt.html')).href :
      deployed || await server.url;
    browser = await launch('chromium');
    const landscape = {width:884,height:430};
    page = await browser.newPage({viewport:landscape, isMobile:true, hasTouch:true});
    page.setDefaultTimeout(20000);
    if (deployed) page.setDefaultNavigationTimeout(120000);
    page.on('pageerror', error => errors.push(error.stack));
    page.on('console', msg => {
      const line = msg.text();
      log.write(line + '\n');
      lines.push(line);
      if (/Lua Error:|\[COROUTINE\] error|^Aborted|^RuntimeError|^WebGL: INVALID_/.test(line)) errors.push(line);
    });
    await page.route('**/*', route => {
      const request = route.request().url();
      if (request.startsWith(url) || /^(data|blob):/.test(request)) return route.continue();
      errors.push('Unexpected network request ' + request);
      return route.abort();
    });
    const wait = t => page.waitForTimeout(t);
    const screen = async name => {
      assert.deepEqual(errors, []);
      await page.screenshot({path:path.join(out, name + '.png')});
    };
    const waitLog = async (pattern, index = 0) => {
      for (let i = 0; i < 180; ++i) {
        assert.deepEqual(errors, []);
        const line = lines.slice(index).find(s => pattern.test(s));
        if (line) return line;
        await wait(120);
      }
      throw new Error('Timed out waiting for ' + pattern);
    };
    const tap = async (x,y) => {
      await page.touchscreen.tap(x,y);
      await wait(290);
    };
    // HUD positions on this 884 x 430 phone, with the whole viewport available to the game.
    const hud = {
      map:[726,30], bag:[768,30], skills:[810,30], menu:[852,30],
      cancel:[724,30], cast:[848,30], page:[789,111], previous:[735,111],
      firstSkill:[735,168], golem:[843,168], bomb:[735,222],
      explore:[731,393], autoAttack:[845,393]
    };
    const openTools = () => openBrowserTools(page);
    const tool = async id => {
      await openTools();
      await page.locator('#' + id).tap();
      assert.ok(!await page.locator('#tools').isVisible());
    };
    const ready = async () => {
      await page.waitForSelector('#panel[hidden]', {state:'attached',timeout:deployed ? 120000 : 20000});
      await page.waitForFunction(() => scene === 0 && touch);
      await wait(500);
    };
    const onMap = () => page.waitForFunction(() => !document.getElementById('save').disabled);
    const hero = alchemist ? '琥珀星火' : '远山旅人';
    const slot = 'u_' + Buffer.from(hero).toString('hex');
    await page.goto(url + '?debug=1');
    await ready();
    await waitLog(/mobile input active/);
    assert.deepEqual(await page.evaluate(() => [canvas.width,canvas.height]), [1266,616]);
    assert.ok(!await page.locator('#tool-open').isVisible());
    await screen('01-menu');
    const openBirth = async hasSaves => {
      const start = lines.length;
      await tap(402, hasSaves ? 137 : 116);
      await waitLog(/done loading module.*Age of Ascendancy/, start);
      await wait(790);
    };
    if (unlocks) {
      // No add-ons or profile edits. Select the actual unlocked rows.
      await openBirth(false);
      await tap(452,105);
      await screen('02-campaign');
      await tap(112,179);
      await waitLog(/set descriptor\s+world\s+Infinite/);
      await tap(234,161);
      await screen('03-difficulty');
      await tap(94,346);
      await waitLog(/set descriptor\s+difficulty\s+Madness/);
      await tap(448,163);
      await tap(306,202);
      await waitLog(/set descriptor\s+permadeath\s+Exploration/);
      await tap(810,384);
      await tap(76,248);
      await tap(79,282);
      await waitLog(/set descriptor\s+subrace\s+Yeek/);
      await tap(309,179);
      await tap(321,284);
      await waitLog(/set descriptor\s+subclass\s+Necromancer/);
      await screen('04-classes');
      await tap(321,211);
      await waitLog(/set descriptor\s+subclass\s+Alchemist/);
      await tap(800,380);
      await tap(64,132);
      await tap(221,56);
      await tap(274,93);
      await screen('05-drolem');
      await tap(608,372);
      await tap(176,88);
      await page.waitForFunction(() => document.activeElement.id === 'ime');
      await page.keyboard.insertText('星烬');
      await wait(370);
      await tap(840,44);
      await screen('06-confirm');
      await tap(796,383);
      await waitLog(/LEVEL_FIRST_FRAME zone=infinite-dungeon/);
      await waitLog(/Loading tile\s+npc\/construct_golem_drolem\.png/);
      await wait(620);
      await tap(61,75);
      await tap(116,387);
      await tap(808,387);
      await wait(330);
      await tap(701,273);
      await onMap();
      await screen('07-map');
      await tool('save');
      await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
      await page.reload();
      await ready();
      const resume = lines.length;
      await tap(425,94);
      await waitLog(/Updating zone name.*无尽地城/, resume);
      await waitLog(/Loading tile\s+npc\/construct_golem_drolem\.png/, resume);
      await onMap();
      await screen('08-resumed');
      console.log('Chromium unlocks PASS • Infinite, Madness, Exploration, Yeek, Necromancer, Drolem and reload');
      return;
    }
    const chooseCharacter = async (mage, hasSaves) => {
      await openBirth(hasSaves);
      await tap(810,384);
      await tap(79,mage ? 132 : 97);
      await tap(318,mage ? 168 : 95);
      await tap(79,169);
      await tap(318,mage ? 206 : 132);
      await tap(817,389);
    };
    await chooseCharacter(alchemist, false);
    await tap(181,84);
    await page.waitForFunction(() => document.activeElement.id === 'ime');
    await tool('type');
    await page.waitForFunction(() => document.activeElement.id === 'ime');
    // A compatibility mousedown follows pointerup on Chromium touchscreens.
    await tap(180,34);
    assert.equal(await page.evaluate(() => document.activeElement.id), 'ime');
    // Simulate composition updates through Chromium, then a mobile keyboard
    // which reports a deletion through beforeinput alone, without a key code.
    const ime = page.locator('#ime');
    const virtualDelete = type => ime.evaluate((el, inputType) => !el.dispatchEvent(
      new InputEvent('beforeinput', {bubbles:true, cancelable:true, inputType})), type);
    await page.keyboard.insertText(hero[0]);
    const compose = await page.context().newCDPSession(page);
    for (const text of ['li', '旅行']) {
      await compose.send('Input.imeSetComposition', {
        text, selectionStart:text.length, selectionEnd:text.length
      });
      await page.waitForSelector('#ime.composing');
      assert.equal(await ime.inputValue(), text);
      assert.equal(await virtualDelete('deleteContentBackward'), false, 'editing the candidate touched the name');
    }
    await compose.send('Input.insertText', {text:hero[1] + '误'});
    await compose.detach();
    await page.waitForFunction(() => !document.querySelector('#ime').value);
    assert.ok(await virtualDelete('deleteContentBackward'), 'soft backspace was ignored');
    await page.keyboard.insertText('误' + hero.slice(2));
    await page.keyboard.press('ArrowLeft');
    await page.keyboard.press('ArrowLeft');
    await page.keyboard.press('ArrowLeft');
    assert.ok(await virtualDelete('deleteContentForward'), 'soft delete was ignored');
    await page.keyboard.press('End');
    await page.keyboard.insertText('错');
    await ime.evaluate(el => {
      for (const type of ['keydown', 'keyup']) {
        el.dispatchEvent(new KeyboardEvent(type, {key:'Backspace', bubbles:true, cancelable:true}));
      }
    });
    await wait(380);
    await tap(840,44);
    await screen('02-name');
    const enterWorld = async (mage, first) => {
      const start = lines.length;
      await tap(796,382);
      await waitLog(mage ? /LEVEL_FIRST_FRAME zone=scintillating-caves/ : /LEVEL_FIRST_FRAME zone=trollmire/, start);
      await wait(620);
      await tap(61,75); // Strength
      await tap(116,387); // +1
      if (first) await screen('03-stats');
      await tap(808,387); // Apply
      await wait(310);
      await tap(697,345); // Introduction
      await onMap();
    };
    await enterWorld(alchemist, true);
    assert.ok(!await page.locator('#tool-open').isVisible());
    assert.ok(!await page.locator('header').isVisible());
    const view = await page.locator('canvas').boundingBox();
    assert.ok(view.y < 1 && view.height >= landscape.height - 1);
    await screen('04-map');
    if (pinch) {
      const result = await page.evaluate(require('./pinch.cjs'));
      const session = await page.context().newCDPSession(page);
      const zoom = () => page.evaluate(() => Number(Module.FS.readFile(
        '/user/.t-engine/4.0/settings/mobile_map_zoom.cfg', {encoding:'utf8'}).split('=')[1]));
      async function drag(start, end) {
        const move = (type, d) => session.send('Input.dispatchTouchEvent', {type,
          touchPoints:d ? [{x:420-d/2, y:200, id:6}, {x:420+d/2, y:200, id:8}] : []});
        await move('touchStart', start);
        for (let i = 1; i <= 10; ++i) {
          await wait(35);
          await move('touchMove', start + (end - start) * i / 10);
        }
        await move('touchEnd');
        await wait(370);
        return zoom();
      }
      const before = await zoom();
      result.spread = await drag(65, 234);
      assert.ok(result.spread > before);
      await screen('05-spread');
      result.pinch = await drag(230, 62);
      assert.ok(result.pinch < result.spread);
      assert.equal(await page.evaluate(() => visualViewport.scale), 1);
      await session.detach();
      await screen('06-pinch');
      await openTools();
      await screen('07-tools');
      console.log('Chromium pinch PASS', result);
      return;
    }
    if (eidolon) {
      // Let a real Trollmire enemy defeat the new adventurer. Never wake
      // the game with a key, pointer move or tap after the lethal hit.
      const encounter = lines.length;
      for (let i = 0; i < 8 && !lines.slice(encounter).some(s => /发现敌人|有敌对目标/.test(s)); i++) {
        await tap(...hud.explore);
        await wait(1100);
      }
      await waitLog(/发现敌人|有敌对目标/, encounter);
      await screen('05-encounter');
      const waitForDeath = async start => {
        const death = /玩家远山旅人等级|击杀了.*远山旅人|没有剩余的生命/;
        let cursor = start, quiet = 0;
        for (let i = 0; i < 300; ++i) {
          const recent = lines.slice(cursor);
          if (recent.some(s => death.test(s))) return;
          cursor = lines.length;
          // Some Trollmire enemies (e.g. a bee swarm) cannot penetrate
          // starting armour. Fight past them and look for another enemy.
          if (recent.some(s => /击中.*远山旅人.*造成/.test(s))) quiet = 0;
          if (++quiet <= 16) await tap(81,357); // wait one turn
          else if (quiet % 3) await tap(...hud.autoAttack);
          else {
            await tap(...hud.explore);
            await wait(750);
          }
        }
        throw new Error('No lethal hit before the turn limit');
      };
      await waitForDeath(encounter);
      await waitLog(/Updating zone name.*艾德隆位面/, encounter);
      await waitLog(/Checking save.*远山旅人.*game/, encounter);
      await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
      await screen('06-autosaved');
      await page.reload();
      await ready();
      const resume = lines.length;
      await tap(425,94);
      await waitLog(/Updating zone name.*艾德隆位面/, resume);
      await onMap();
      await screen('07-restored');
      await wait(640);
      for (let i = 0; i < 5 && await page.evaluate(() => scene === 2); i++) await tap(122,357);
      await page.waitForFunction(() => scene === 1);
      await screen('08-eidolon');
      const back = lines.length;
      await tap(400,291); // return to the original map
      await waitLog(/Updating zone name.*巨魔沼泽/, back);
      await onMap();
      await screen('09-returned');
      await waitForDeath(back);
      await waitLog(/Checking save.*远山旅人.*game/, back);
      await page.waitForFunction(() => scene === 1 && !saves.pending && saves.lastSave && !saves.failure);
      await screen('10-death');
      const restart = lines.length;
      await tap(366,280); // restart the same character
      await screen('10a-confirm-restart');
      await tap(351,244); // confirm discarding the dead test character
      await waitLog(/auto_quickbirth.*远山旅人/, restart);
      await waitLog(/done loading module.*Age of Ascendancy/, restart);
      await wait(660);
      await screen('11-quickbirth');
      await tap(580,237); // confirm replacing the dead hero in this test profile
      await waitLog(/LEVEL_FIRST_FRAME zone=trollmire/, restart);
      await onMap();
      await wait(530);
      await screen('12-restarted');
      await tool('save');
      await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
      assert.deepEqual(await page.evaluate(() => Characters.list(Module.FS)), [slot]);
      console.log('Chromium adventure PASS • Eidolon autosave with no input, reload, return, last life, restart');
      return;
    }
    if (vault) {
      const saveAndReload = async () => {
        await tool('save');
        await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
        await page.reload();
        await ready();
      };
      await saveAndReload();
      const second = alchemist ? '远山旅人' : '琥珀星火';
      await chooseCharacter(!alchemist, true);
      await tap(181,84);
      await page.waitForFunction(() => document.activeElement.id === 'ime');
      await page.keyboard.insertText(second);
      await wait(380);
      await tap(840,44);
      await screen('05-name');
      await enterWorld(!alchemist, false);
      await screen('06-map');
      await saveAndReload();
      // Both four-character names used to become the same twelve underscores
      // in the vault, even with two separate campaigns in the save list.
      const info = await page.evaluate(() => {
        const fs = Module.FS, base = '/user/.t-engine/4.0/tome/vault/';
        const slots = fs.readdir(base).filter(d => !d.startsWith('.')).sort();
        const templates = slots.map(d => {
          const desc = fs.readFile(base + d + '/desc.lua', {encoding:'utf8'});
          const size = fs.stat(base + d + '/character.teac').size;
          return {desc, size};
        });
        return {saves:Characters.list(fs), slots, templates};
      });
      const names = [hero, second].sort();
      const ids = names.map(n => 'u_' + Buffer.from(n).toString('hex'));
      assert.deepEqual(info.saves, ids);
      assert.deepEqual(info.slots, ids);
      for (const [i, name] of names.entries()) {
        assert.ok(info.templates[i].desc.includes(name));
        assert.ok(info.templates[i].size > 0);
      }
      await chooseCharacter(false, true);
      await tap(86,133); // Load premade
      await screen('07-vault');
      const beforeLoad = lines.length;
      await tap(344,115); // 远山旅人
      await tap(276,366); // Load
      await waitLog(/角色切换至.*远山旅人/, beforeLoad);
      await screen('08-confirm');
      await tap(580,237); // Confirm in this disposable profile
      await waitLog(/LEVEL_FIRST_FRAME zone=trollmire/, beforeLoad);
      await onMap();
      await screen('09-restarted');
      await saveAndReload();
      assert.deepEqual(await page.evaluate(() => Characters.list(Module.FS)), ids);
      console.log('Chromium vault PASS • two independent Chinese names, campaigns and character templates after reload');
      return;
    }
    if (alchemist) {
      await tool('sound');
      await page.waitForFunction(() => effects.enabled && effects.context.state === 'running');
      const cast = async () => {
        const before = lines.length;
        await tap(...hud.bomb);
        await waitLog(/琥珀星火施放了.*炸弹投掷/, before);
        await page.waitForFunction(() => scene === 1);
        assert.ok(await page.locator('#save').isDisabled());
      };
      await cast();
      await screen('05-aim');
      await tap(...hud.cancel);
      await onMap();
      await cast(); // cancelling must not start the cooldown
      const start = lines.length;
      // The caves are procedural. Pick a nearby tile with a clear line.
      for (const [x, y] of [[505,205], [417,117], [327,205], [461,250]]) {
        await tap(x,y);
        if (await page.evaluate(() => scene === 1)) await tap(...hud.cast);
        if (await page.evaluate(() => scene === 2)) break;
      }
      await waitLog(/\[SFX\] talents\/arcane/, start);
      await onMap();
      await screen('06-cast');
      const cooled = async () => {
        const before = lines.length;
        await tap(...hud.bomb);
        await waitLog(/炸弹投掷(?:还有3回合才能冷却|仍在冷却中，还需3回合)/, before);
        assert.equal(await page.evaluate(() => scene), 2, 'cooling talent re-entered targeting');
        assert.ok(!lines.slice(before).some(line => /琥珀星火施放了.*炸弹投掷/.test(line)));
      };
      await cooled();
      await tool('save');
      await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
      await page.reload();
      await ready();
      const reloading = lines.length;
      await tap(425,94);
      await waitLog(/Updating zone name.*闪光洞穴/, reloading);
      await onMap();
      await wait(500);
      await cooled();
      await screen('07-reloaded');
      await tap(...hud.golem);
      await waitLog(/\[CHAT\] Loading.*alchemist-golem/, reloading);
      await screen('08-golem');
      await tap(351,380);
      await onMap();
      assert.deepEqual(errors, []);
      console.log('Chromium alchemist PASS • caves, cancel, retarget, throw bomb, cooldown, reload, golem chat');
      return;
    }
    // Navigate the touch-only controls before moving the player. A full
    // round trip must restore gameplay and the first page of talents.
    const inspectDialog = async name => {
      await page.waitForFunction(() => scene === 1);
      assert.ok(await page.locator('#save').isDisabled());
      await wait(360); // allow the opening animation to reach full size
      await screen(name);
      await tool('back');
      await onMap();
    };
    await openTools();
    await onMap();
    await screen('04-tools');
    await page.locator('#tools .close').tap();
    await page.waitForFunction(() => document.activeElement === canvas && scene === 2);
    await tap(...hud.menu);
    assert.ok(!await page.locator('#tool-open').isVisible(), 'duplicate game menu shortcut');
    await tap(390,123); // Web Settings follows Save.
    await screen('04-native');
    await tap(380,238);
    await page.waitForFunction(() => effects.enabled && toolsInMenu && !tools.open);
    await tap(380,238);
    await tap(380,93);
    await tap(370,243);
    await page.waitForFunction(() => shaders.values().quality === 2);
    await tap(380,202); // Restart must never discard a live character.
    await page.waitForFunction(() => scene === 1 && !toolsInMenu && !shaders.canReload());
    await screen('04-must-save');
    await tool('back');
    await page.waitForFunction(() => toolsInMenu);
    await tap(380,93);
    await tap(370,193);
    await page.waitForFunction(() => !shaders.changed() && !effects.enabled);
    await tap(380,274); // No music installed. Add-ons must be read-only.
    await page.waitForSelector('#addon-manager[open]');
    assert.ok(await page.locator('#addon-locked').isVisible());
    assert.ok(!await page.locator('#addon-select:visible:enabled').count());
    await page.locator('#addon-manager .close').tap();
    await onMap();
    console.log('PASS in-game Web Settings, protected restart and read-only add-ons');
    await tap(...hud.map);
    await inspectDialog('04b-map-overview');
    await tap(...hud.skills);
    await tap(121,276); // Stunning Blow in the skill list
    await inspectDialog('04c-skills');
    await tap(...hud.page);
    await page.waitForFunction(() => scene === 1);
    await screen('04d-pages');
    await tap(381,186); // page 2, empty
    await onMap();
    await screen('04e-page2');
    await tap(...hud.previous);
    const pointer = await page.context().newCDPSession(page);
    await pointer.send('Input.dispatchTouchEvent', {type:'touchStart',touchPoints:[{x:842,y:332}]});
    await wait(700);
    await pointer.send('Input.dispatchTouchEvent', {type:'touchEnd',touchPoints:[]});
    await pointer.detach();
    await inspectDialog('04f-bind');
    for (const [y, name] of [[159,'04g-character'], [195,'04h-quests'], [231,'04i-settings'], [267,'04j-guide']]) {
      await tap(...hud.menu);
      await tap(392,y);
      await inspectDialog(name);
    }
    await tap(...hud.firstSkill);
    await page.waitForFunction(() => scene === 1);
    assert.ok(await page.locator('#save').isDisabled());
    await screen('04a-target');
    await tap(...hud.cancel);
    await onMap();

    const movement = /Actor:move.*远山旅人\s+move from\s+(\d+)\s+(\d+)\s+to\s+(\d+)\s+(\d+)/;
    let move, back;
    for (const [x,y,rx,ry] of [[125,358,39,358],[81,397,81,314],[81,314,81,397],
      [124,398,38,314],[124,314,38,398]]) {
      const before = lines.length;
      await tap(x,y);
      const m = lines.slice(before).find(s => movement.test(s))?.match(movement);
      if (m && (m[1] !== m[3] || m[2] !== m[4])) {
        move = m; back = [rx,ry];
        break;
      }
    }
    assert.ok(move, 'touch movement blocked');
    await tap(...hud.bag);
    await waitLog(/Loading tile.*object\/artifact\/orb_scrying/);
    await screen('05-inventory');
    await tool('sound');
    await page.waitForFunction(() => effects.enabled && effects.context.state === 'running');
    const inventory = lines.length;
    await tap(59,148); // equipped greatsword
    await tap(68,391); // unequip
    await waitLog(/\[SFX\] actions\/takeoff/, inventory);
    await tap(263,42); // weapons only, regardless of starter items such as the chest
    await tap(321,75); // unequipped sword
    await tap(68,391); // re-equip
    await waitLog(/\[SFX\] actions\/wear/, inventory);
    assert.ok(!lines.slice(inventory).some(line => line.includes('[SFX] ui/subtle_button_sound')));
    assert.ok(await page.evaluate(() => !effects.cache.has('ui/subtle_button_sound')));
    await tool('sound');
    assert.equal(await page.locator('#sound').getAttribute('aria-pressed'), 'false');
    assert.ok(await page.evaluate(() => !effects.active.size));
    await tool('back');
    await onMap();
    const beforeRotate = lines.length;
    await page.setViewportSize({width:430,height:884});
    await wait(400);
    assert.ok(await page.locator('#rotate').isVisible());
    await screen('06-portrait');
    await page.setViewportSize(landscape);
    await wait(450);
    assert.ok(!await page.locator('#rotate').isVisible());
    await onMap();
    assert.ok(!lines.slice(beforeRotate).some(s => /done loading module/.test(s)));
    if (!deployed && !file) {
      // A failed write must stay actionable even though the HUD has no toolbar.
      await page.waitForFunction(() => !saves.pending);
      await page.evaluate(() => {
        const sync = saves.sync;
        saves.sync = (populate, done) => {
          if (!saves.writingCharacter) return sync(populate, done);
          saves.sync = sync;
          done(new Error('Simulated write failure'));
        };
      });
    }
    await tool('save');
    if (!deployed && !file) {
      await page.waitForSelector('#tool-open.failure');
      assert.match(await page.locator('#notice').textContent(), /写入失败/);
      await screen('06a-write-failed');
      await tool('retry');
    }
    await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
    assert.ok(await page.evaluate(id => Characters.list(Module.FS).includes(id), slot));
    await page.waitForSelector('#notice:visible');
    assert.match(await page.locator('#notice').textContent(), /已保存/);
    await screen('07-saved');
    await page.waitForSelector('#notice', {state:'hidden', timeout:4000});
    assert.ok(!await page.locator('#tool-open').isVisible());
    await page.reload();
    await ready();
    const resume = lines.length;
    await tap(425,94);
    await waitLog(/Updating zone name.*巨魔沼泽/, resume);
    await onMap();
    await wait(620);
    await screen('08-resumed');
    await tap(...back);
    const moved = (await waitLog(movement, resume)).match(movement);
    assert.deepEqual(moved.slice(1,3), move.slice(3,5), 'touch position changed on resume');
    assert.deepEqual(moved.slice(3,5), move.slice(1,3), 'touch controls did not return to the entrance');
    const leaving = lines.length;
    await tap(...hud.menu);
    await screen('08a-menu');
    await tap(391,304); // Main menu
    await tap(370,240); // Save and return
    await waitLog(/done loading module.*Main Menu/, leaving);
    await ready();
    await page.waitForFunction(() => !saves.pending && saves.lastSave && !saves.failure);
    await screen('09-saved-menu');
    await tap(407,313); // Exit
    await screen('09a-confirm-exit');
    await tap(535,237); // Cancel keeps the same save and the menu usable.
    await ready();
    assert.ok(await page.evaluate(id => Characters.list(Module.FS).includes(id), slot));
    await tap(407,313);
    await tap(349,237); // Confirm
    await page.waitForSelector('#restart:visible');
    await page.waitForFunction(() => !saves.pending && cleanExit);
    await screen('10-exit');
    await page.locator('#restart').tap();
    await ready();
    assert.ok(await page.evaluate(id => Characters.list(Module.FS).includes(id), slot));
    await screen('11-restarted');
    assert.deepEqual(errors, []);
    console.log('Chromium touch PASS • birth, IME, tools, skills, pages, binding, character, quests, settings, guide, movement, equipment, sound, rotation, save, reload and exit');
  } catch (error) {
    if (page) await page.screenshot({path:path.join(out, 'failure.png'), timeout:3500}).catch(() => {});
    console.error(lines.slice(-6).join('\n'));
    throw error;
  } finally {
    if (browser) await browser.close();
    server?.close();
    log.end();
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
