import {portraits,layouts,sampleCell} from './index.mjs'
import {magick} from '../../base_items/pixels.mjs'
import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {fileURLToPath} from 'node:url'
import {mkdirSync,writeFileSync,readdirSync,readFileSync} from 'node:fs'
const root=fileURLToPath(new URL('../../../../',import.meta.url))
const dir=root+'build/web/art-qa/portraits/'
const original=root+'game/modules/tome/data/gfx/open_art/portrait/'
const sha=b=>createHash('sha256').update(b).digest('hex')
mkdirSync(dir,{recursive:true})
const manifest=[],files=[]
for(const [i,layout] of layouts.entries()){
  const [w,h,n,m,names]=layout
  const png=readFileSync(new URL('./'+(i+1)+'.png',import.meta.url))
  assert.equal(png.readUInt32BE(16),w)
  assert.equal(png.readUInt32BE(20),h)
  // Poison all four edges. Every pixel sampled from a synthetic sheet
  // must equal the transformed interior of its own cell.
  const raw=Buffer.alloc(3*w*h,255)
  for(let y=0;y<h;y++) for(let x=0;x<w;x++){
    const u=x*n/w,v=y*m/h
    if(Math.min(Math.abs(u-Math.round(u))*w/n,Math.abs(v-Math.round(v))*h/m)<2) continue
    const k=Math.floor(u)+n*Math.floor(v)
    raw.writeUIntBE((110+7*k)*0x010101,(y*w+x)*3,3)
  }
  names.forEach((_,k)=>{
    const probe=sampleCell(raw,layout,k)
    assert.equal(probe.size,116**2)
    const want=Math.round((110+7*k)*1.04)
    for(const rgb of probe.values()) assert(rgb.every(c=>c===want),'cell bleed '+i+'/'+k)
  })
}
portraits((path,b)=>{
  assert(/^portrait\/[a-z_]+\.png$/.test(path))
  assert(Buffer.isBuffer(b) && b.length===128*128*4)
  const palette=new Set()
  let visible=0
  for(let i=0;i<128*128;i++){
    const x=i%128,y=i>>7,u=Math.min(x,127-x),v=Math.min(y,127-y)
    const value=b.readUInt32BE(4*i)
    if(Math.min(u,v)<2 || u+v<14) assert.equal(value,0)
    else {assert.equal(value&255,255);palette.add(value);visible++}
  }
  assert(palette.size>=30 && palette.size<=48,path+' '+palette.size)
  const file=dir+path.slice(9)
  const png=magick(['-size','128x128','-depth','8','rgba:-','-strip','-define','png:exclude-chunk=all','PNG32:-'],b)
  assert.deepEqual([...png.subarray(16,26)],[0,0,0,128,0,0,0,128,8,6])
  writeFileSync(file,png)
  files.push(file)
  manifest.push({path,colors:palette.size,visible,rgba:sha(b)})
})
assert.equal(files.length,39)
assert.deepEqual(manifest.map(e=>e.path.slice(9)).sort(),readdirSync(original).filter(p=>p.endsWith('.png')).sort())
assert.equal(new Set(manifest.map(e=>e.rgba)).size,39)
for(const size of [128,64]){
  magick(['montage',...files,'-tile',size===64?'8x5':'6x7','-geometry',size+'x'+size+'+2+2','-background',size===64?'#36484e':'#161525',dir+'grid-'+size+'.png'])
}
const report=JSON.stringify(manifest,null,2)+'\n'
writeFileSync(dir+'manifest.json',report)
console.log('PASS 39 portraits, 128x128 RGBA8, isolated sampling, palette, alpha, original file set. SHA256',sha(report))
