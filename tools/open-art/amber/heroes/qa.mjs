import assert from 'node:assert/strict'
import {fileURLToPath} from 'node:url'
import {mkdirSync,readdirSync,writeFileSync} from 'node:fs'
import {createHash} from 'node:crypto'
import {heroes} from './index.mjs'
import {magick} from '../../base_items/pixels.mjs'
const root=fileURLToPath(new URL('../../../../',import.meta.url))
const dir=root+'build/web/art-qa/heroes/'
mkdirSync(dir,{recursive:true})
const expected=readdirSync(root+'game/modules/tome/data/gfx/open_art/player').filter(n=>n.endsWith('.png')).sort()
const manifest=[],files=[]
heroes((path,b)=>{
  assert(path.startsWith('player/') && Buffer.isBuffer(b) && b.length===16384)
  const colors=new Set(), xy=[]
  for(let p=0;p<4096;p++){
    const pixel=b.readUInt32BE(p*4)
    if(!pixel) continue
    assert.equal(pixel&255,255)
    colors.add(pixel)
    const x=p%64,y=p>>6
    assert(Math.min(x,y,63-x,63-y)>=3,path)
    xy.push([x,y])
  }
  assert(colors.size<=23 && xy.length>500,path)
  const file=dir+path.slice(7)
  files.push(file)
  manifest.push({path,colors:colors.size,pixels:xy.length,sha256:createHash('sha256').update(b).digest('hex')})
  magick(['-size','64x64','-depth','8','rgba:-','-strip','PNG32:'+file],b)
})
assert.deepEqual(manifest.map(o=>o.path.slice(7)).sort(),expected)
assert.equal(new Set(manifest.map(o=>o.sha256)).size,45)
writeFileSync(dir+'manifest.json',JSON.stringify(manifest,null,2)+'\n')
for(const [size,bg] of [[64,'#43533d'],[32,'#252239'],[32,'#c6aa78']]){
  const out=dir+'grid-'+size+'-'+bg.slice(1)+'.png'
  magick(['montage',...files,'-background',bg,'-tile','9x5','-geometry',size+'x'+size+'+1+1',out])
}
console.log('45 distinct heroes OK')
const npc=root+'game/modules/tome/data/gfx/open_art/npc/'
magick(['montage',files[0],npc+'humanoid_human_warrior.png',files[1],npc+'humanoid_human_bandit.png',
  files[2],npc+'humanoid_human_bandit_lord.png',files[28],npc+'humanoid_yeek_wayist.png',
  '-tile','4x2','-background','#414644','-geometry','64x64+2+2',dir+'npc-pairs.png'])
magick([files[0],'-sample','640x640',dir+'inspect.png'])
