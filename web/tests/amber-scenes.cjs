'use strict';
// Compare two already built, local Open Art sites on the same seeded map.
// No player profiles or uploads. Instrument only the test page's MEMFS.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const {root, launch, serveStatic} = require('./driver.cjs');

const [browserName, before, after, ...flags] = process.argv.slice(2);
const sites = [before,after].map(p => fs.realpathSync(p));
const mobile = flags.includes('--touch'), reveal = !flags.includes('--natural');
const zoom = flags.includes('--half') ? '0.5' : 'false';
const zones = flags.find(f => f.startsWith('--zones='))?.slice(8).split(',') ||
  ['trollmire','scintillating-caves','ruins-kor-pul','town-derth','norgos-lair','slime-tunnels'];
assert(zones.length && new Set(zones).size === zones.length);
assert(zones.every(z => /^[a-z0-9-]+$/.test(z)));
assert(!zones.slice(0,-1).includes('portrait'), 'Capture the dialogue last');
const fixture = fs.readFileSync(path.join(__dirname,'amber-scenes.lua'),'utf8')
  .replace('"__VIEWS__"',zones.map(z => JSON.stringify(z)).join(','))
  .replace('false, false -- OPTIONS',String(reveal)+', '+zoom);
const preview = `
do
  local finish = _M.atEnd
  function _M:atEnd(status,...)
    if status == "created" then
      assert(self.actor ~= self.actor_base)
      print("ART_PREVIEW",self.actor.image)
    end
    return finish(self,status,...)
  end
end
`;
const hasAmber = [];
const revisions = sites.map(site => {
  const {version,files} = JSON.parse(fs.readFileSync(path.join(site,'assets.json')));
  assert(files.some(([p]) => p.endsWith('/gfx/open_art/aliases.lua')));
  assert(!files.some(([p]) => /\/gfx\/(shockbolt|effects)\//i.test(p)));
  hasAmber.push(files.some(([p]) => p.endsWith('/gfx/open_art/terrain/amber/cedar.png')));
  return version;
});
const folder = path.join(root,'build/web/tests/amber');
fs.mkdirSync(folder,{recursive:true});
const out = fs.mkdtempSync(path.join(folder,browserName+'-'));
console.log(out);
process.env.HOME = out;
process.env.TMPDIR = out;
const results = {};
async function capture(site,label) {
  const mode = mobile ? 'mobile' : 'desktop';
  const prefix = label+'-'+mode;
  const server = serveStatic(site);
  let browser, page;
  try {
    const url = await server.url;
    browser = await launch(browserName);
    const context = await browser.newContext({
      serviceWorkers:'block',hasTouch:mobile,
      ...(browserName==='chromium'?{isMobile:mobile}:{}),
      viewport:mobile?{width:884,height:430}:{width:1280,height:800}
    });
    await context.route('**/*',async route => {
      const href = route.request().url();
      if (!href.startsWith(url) && !/^(data|blob):/.test(href)) return route.abort();
      if (href.split('?')[0] !== url+'app.js') return route.continue();
      const marker = 'await assets(Module.FS);';
      const js = fs.readFileSync(path.join(site,'app.js'),'utf8');
      assert(js.includes(marker));
      const append = (file,source) => "{const fs=Module.FS,file="+JSON.stringify('/game/modules/tome/'+file)+
        ";fs.writeFile(file,fs.readFile(file,{encoding:'utf8'})+"+JSON.stringify('\n'+source)+");}";
      const script = append('class/Game.lua',fixture) + append('dialogs/Birther.lua',preview);
      await route.fulfill({contentType:'application/javascript',body:js.replace(marker,()=>marker+script)});
    });
    page = await context.newPage();
    const lines=[],errors=[];
    page.on('pageerror',e => errors.push(e.message));
    page.on('console',m => {
      const s=m.text();
      if (/Lua Error:|\[COROUTINE\] error|^Aborted|^RuntimeError|WebGL: INVALID_/.test(s)) errors.push(s);
      if (/^ART_|LEVEL_FIRST_FRAME|done loading module|OPEN_ART MISS/.test(s)) {
        lines.push(s);
        fs.appendFileSync(path.join(out,prefix+'.log'),s+'\n');
      }
    });
    const wait = t => page.waitForTimeout(t);
    const log = async re => {
      for (let i=0;i<400;i++) {
        assert.deepEqual(errors,[]);
        const found=lines.find(s=>re.test(s));
        if(found) return found;
        await wait(120);
      }
      throw Error('Missing '+re+' '+lines.slice(-4));
    };
    const tap = async (x,y) => {await page.touchscreen.tap(x,y);await wait(300)};
    await page.goto(url+'?debug=1');
    await page.waitForSelector('#panel[hidden]',{state:'attached'});
    await page.waitForFunction(m=>scene===0 && !!touch===m,mobile);
    await wait(600);
    if(mobile) await tap(402,116);
    else await page.keyboard.press('Enter');
    await log(/done loading module.*Age of Ascendancy/);
    await wait(900);
    await require('./'+mode+'-birth.cjs')({page,tap,log,name:'Rowan'});
    const previewPath=(await log(/^ART_PREVIEW/)).trim().split(/\s+/).pop();
    for (const zone of zones) {
      await page.waitForFunction(()=>scene===2 && !saves.pending && !automatic.busy);
      if(mobile) await tap(81,357);
      else await page.keyboard.press('Numpad5');
      const line=await log(new RegExp('^ART_SCENE\\s+'+zone+'\\s'));
      if(hasAmber['AB'.indexOf(label)]) {
        const player=(await log(/^ART_PLAYER/)).trim().split(/\s+/);
        assert.equal(player[3],'player/class_berserker.png','A portable save must keep the original key');
        assert.equal(player[4],player[2]==='Female'?'player/amber/class_berserker_female.png':player[3]);
        assert.equal(player[4],previewPath,'Birth preview and the map must show the same outfit');
        assert.deepEqual(lines.filter(s=>/OPEN_ART MISS.*\s(terrain|player|portrait|store|trap)\//.test(s)),[]);
      }
      if (zone==='slime-tunnels') await log(/^ART_ORBS_OK/);
      if (zone==='portrait') await log(/^ART_FACE/);
      console.log(prefix,line);
      await wait(900);
      if(zone!=='portrait') await page.waitForFunction(()=>scene===2 && !saves.pending &&
        !automatic.busy && document.getElementById('notice').hidden);
      assert.deepEqual(errors,[]);
      const key=prefix+'-'+zone;
      results[key]=line.trim();
      await page.screenshot({path:path.join(out,key+'.png')});
    }
    await context.close();
  } catch (error) {
    await page?.screenshot({path:path.join(out,prefix+'-error.png')}).catch(()=>{});
    throw error;
  } finally {
    try {await browser?.close()} finally {await server.close()}
  }
}
(async()=>{
  for (const [index,site] of sites.entries()) await capture(site,'AB'[index]);
  fs.writeFileSync(path.join(out,'results.json'),
    JSON.stringify({browserName,revisions,mobile,reveal,zoom,seed:479,results},null,2));
  for (const key of Object.keys(results).filter(k=>k.startsWith('A'))) {
    assert.equal(results[key],results['B'+key.slice(1)],key+' mismatch');
  }
  console.log('PASS',zones.length,'matched maps, hero locations, dimensions and cameras');
})().catch(e=>{console.error(e);process.exitCode=1});
