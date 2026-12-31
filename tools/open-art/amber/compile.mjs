// Offline only. The browser consumes the resulting ordinary PNGs.
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {join, dirname, resolve} from 'node:path'
import {fileURLToPath} from 'node:url'
import {createHash} from 'node:crypto'
import {magick} from '../base_items/pixels.mjs'
import {Ink} from './ink.mjs'
import {grass} from './field.mjs'
import {canopy} from './canopy.mjs'
import {dungeon} from './dungeon.mjs'
import {gates} from './gates.mjs'
import {atlas} from './atlas.mjs'
import {strata} from './strata.mjs'
import {rivers} from './rivers.mjs'
import {heroes} from './heroes/index.mjs'
import {portraits} from './portraits/index.mjs'
import {market} from './market.mjs'
import {summit} from './summit.mjs'
import {paths} from './paths.mjs'
import {kindreds} from './kindreds.mjs'
import {companions} from './companions/index.mjs'

const here=fileURLToPath(new URL('.',import.meta.url))
const output=resolve(process.argv[2]||'build/web/art-qa/compiled')
const manifest=JSON.parse(readFileSync(join(here,'../asset_manifest.json')))
const prefix='game/modules/tome/data/gfx/open_art/'
const base=new Map(manifest.assets.filter(a=>a.output.startsWith(prefix)).map(a=>[a.output.slice(prefix.length),a]))
const entries=new Map()
const hash=b=>createHash('sha256').update(b).digest('hex')
const covered=/^(terrain|player|portrait|store|trap)\/[a-z0-9_-]+(\/[a-z0-9_-]+)*\.png$/

function put(path,art) {
  const {bytes,w,h}=art instanceof Ink ? art : new Ink(64,64,art)
  if(!covered.test(path) || entries.has(path))
    throw Error('Duplicate or invalid name '+path)
  if(!base.has(path) && !/^(terrain|player|portrait)\/amber\//.test(path)) throw Error('Unexpected tile '+path)
  const shape=path==='terrain/amber/summit.png' ? w===256 && h===512 : [64,128].includes(w) && [64,128].includes(h)
  if(!Buffer.isBuffer(bytes)||bytes.length!==w*h*4 || !shape)
    throw Error('Bad pixels '+path)
  let count=0,visible=0
  for(let i=3;i<bytes.length;i+=4) {
    if(bytes[i]===255) count++
    if(bytes[i]) visible++
  }
  if(!visible) throw Error('Empty tile '+path)
  const png=magick(['-size',w+'x'+h,'-depth','8','rgba:-','-strip','-define','png:exclude-chunk=all',
    '-define','png:compression-level=9','PNG32:-'],bytes)
  const file=join(output,path)
  mkdirSync(dirname(file),{recursive:true})
  writeFileSync(file,png)
  entries.set(path,{width:w,height:h,opaque:count===w*h,sha256:hash(png),
    replaces:base.get(path)?.output_sha256||null})
}

const terrain=(name,art)=>put('terrain/'+name+'.png',art)
let masonry
const raw=(name,art)=>{
  if(name==='granite_wall1.png') masonry=new Ink(64,64,art)
  put('terrain/'+name,art)
}
grass(terrain)
canopy(terrain)
dungeon(raw)
gates(raw)
atlas(terrain,masonry)
strata(terrain,masonry)
rivers(terrain)
heroes(put)
portraits((name,buf)=>put(name,new Ink(128,128,buf)))
market(put)
summit(terrain)
paths(terrain)
kindreds(put)
companions(put)
const missing=[...base.keys()].filter(p=>covered.test(p)&&!entries.has(p))
console.log(entries.size+' sprites, '+[...entries].filter(([,e])=>!e.replaces).length+' additions, '+missing.length+' untouched')
if(missing.length) throw Error('Missing sprites: '+missing.join(' '))
writeFileSync(join(output,'index.json'),JSON.stringify(Object.fromEntries([...entries].sort()),null,2)+'\n')
