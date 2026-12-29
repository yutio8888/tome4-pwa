// Assemble a review board from actual map images. No source art is modified.
import {readFileSync, writeFileSync, mkdtempSync, rmSync} from 'node:fs'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {fileURLToPath} from 'node:url'
import {magick} from '../base_items/pixels.mjs'

const root=fileURLToPath(new URL('.',import.meta.url))
const pack=join(root,'../../../game/modules/tome/data/gfx/open_art')
const [batch,dir=join(root,'approved'),out=join(root,'../qa/qa_npc_'+batch+'.png')]=process.argv.slice(2)
if(!/^\d+_[a-z0-9_]+$/.test(batch || '')) throw Error('Specify a batch')
const read=path=>JSON.parse(readFileSync(join(root,path),'utf8'))
const {cells,grid}=read(batch+'/atlas.json')
const roster=read('roster.json')
const before=read('before.json')
const tmp=mkdtempSync(join(tmpdir(),'te4-npc-board-'))
const cols=Math.min(4,grid[0]), W=335, H=194, items=cells.filter(Boolean)
const width=cols*W+18, height=Math.ceil(items.length/cols)*H+76
const args=['-size',width+'x'+height,'xc:#10171b','-font','DejaVu-Sans']
const text=(x,y,sz,color,label)=>args.push('-pointsize',''+sz,'-fill',color,'-annotate','+'+x+'+'+y,label)
const put=(x,y,path,pct=100)=>{
  args.push('(',path)
  if(pct!==100) args.push('-filter',pct<100?'Triangle':'Point','-resize',pct+'%')
  args.push(')','-geometry','+'+x+'+'+y,'-compose','Over','-composite')
}
try {
  text(17,31,20,'#f6d69e','OPEN ART   /   '+batch.replaceAll('_',' ').toUpperCase())
  text(17,53,13,'#98b9c2','Previous   ·   Stone 64 px   ·   Grass 64 px   ·   32 px      /      '+items.length+' sprites      /      baseline '+before.revision)
  items.forEach(({key},i)=>{
    if(!/^[a-z0-9_-]+$/.test(key))throw Error('Invalid key')
    const info=roster[key], file=join(dir,key+'.png')
    const old=join(tmp,i+'.png')
    const bytes=Buffer.from(before.images[info.before],'base64')
    writeFileSync(old,bytes)
    const x=13+i%cols*W,y=65+Math.floor(i/cols)*H
    args.push('-fill','#202c33','-draw','rectangle '+x+','+y+' '+(x+W-10)+','+(y+H-10))
    const caption=info.name.length>38?info.name.slice(0,37)+'…':info.name
    text(x+10,y+20,13,'#e7edeb',caption)
    const top=y+29, bottom=top+128
    put(x+13,bottom-bytes.readUInt32BE(20),old)
    for(const [dx,tile] of [[90,'oldstone_floor'],[167,'grass']]){
      for(let dy=0;dy<info.height;dy+=64) put(x+dx,bottom-64-dy,join(pack,'terrain',tile+'.png'))
      put(x+dx,bottom-info.height,file)
    }
    put(x+270,bottom-info.height/2,file,50)
    const label=key.length>44?key.slice(0,17)+'…'+key.slice(-25):key
    text(x+10,y+176,11,'#92b4b9',label)
  })
  magick([...args,'-strip',out])
} finally {
  rmSync(tmp,{recursive:true,force:true})
}
