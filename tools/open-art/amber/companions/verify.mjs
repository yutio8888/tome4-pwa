import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {fileURLToPath} from 'node:url'
import {readFileSync,writeFileSync,mkdirSync} from 'node:fs'
import {heroes} from '../heroes/index.mjs'
import {companions} from './index.mjs'
import {magick} from '../../base_items/pixels.mjs'

const dir=fileURLToPath(new URL('../../../../build/web/art-qa/companions/',import.meta.url))
mkdirSync(dir,{recursive:true})
const hash=b=>createHash('sha256').update(b).digest('hex')
const read=name=>readFileSync(new URL(name,import.meta.url))
for(const line of read('sources.sha256').toString().trim().split('\n')){
  const [digest,file]=line.split('  ')
  const raw=read(file)
  assert.equal(hash(raw),digest,file)
  if(file.endsWith('.png')) {
    assert.equal(raw.readUInt32BE(16),1254)
    assert.equal(raw.readUInt32BE(20),1254)
  }
}
const original=[]
heroes((path,b)=>{if(original.length<27)original.push([path,b])})
const generated=new Map(),manifest=[]
const suffixes='ffmmfmfmf'+'fmffmmfff'+'ffmffffmf'
companions((path,b)=>{
  const n=generated.size
  const [old,ref]=original[n]
  const suffix=suffixes[n]==='f'?'female':'male'
  assert.equal(path,old.replace('player/','player/amber/').replace('.png','_'+suffix+'.png'))
  assert(!generated.has(path))
  assert(Buffer.isBuffer(b) && b.length===16384)
  const palette=new Set()
  let opaque=0
  for(let i=0;i<4096;i++){
    const x=i%64,y=i>>6,pixel=b.readUInt32BE(i*4)
    if(y>=57) assert.equal(pixel,ref.readUInt32BE(i*4),'foot ring '+path)
    if(pixel===0) continue
    assert.equal(pixel&255,255)
    assert(Math.min(x,y,63-x,63-y)>=3,path)
    palette.add(pixel)
    opaque++
  }
  assert(opaque>650 && palette.size<=23,path)
  const digest=hash(b)
  assert.notEqual(digest,hash(ref))
  generated.set(path,b)
  manifest.push({old,path,sheet:Math.floor(n/9)+1,cell:n%9+1,colors:palette.size,opaque,rgba:digest})
})
assert.equal(generated.size,27)
assert.equal(new Set(manifest.map(row=>row.rgba)).size,27)
let repeats=0
companions((key,b)=>{assert.deepEqual(b,generated.get(key));repeats++})
assert.equal(repeats,27)
const flags=['-strip','-define','png:exclude-chunk=all']
for(const [path,b] of generated){
  magick(['-size','64x64','-depth','8','rgba:-',...flags,'PNG32:'+dir+path.split('/').pop()],b)
}
// Three pairs per row. Preserve a narrow gap within a pair and a wider gap between jobs.
for(const size of [64,32]){
  const stride=2*size+Math.round(size/3), step=size+Math.round(size/8)
  const w=stride*3,h=step*9
  const canvas=Buffer.alloc(w*h*4)
  for(let i=0;i<w*h;i++)canvas.writeUInt32BE(0x161628ff,4*i)
  for(const [i,{path}] of manifest.entries()){
    const x=i%3*stride,y=Math.floor(i/3)*step
    const bg=size===64?0x46503fff:0x303449ff
    for(let r=0;r<step-2;r++) for(let c=0;c<stride-5;c++)
      canvas.writeUInt32BE(bg,4*((y+r)*w+x+c))
    for(const [j,raw] of [original[i][1],generated.get(path)].entries()){
      const sprite=size===64?raw:magick(['-size','64x64','-depth','8','rgba:-','-resize','32x32','rgba:-'],raw)
      for(let k=0;k<size*size;k++){
        const a=sprite[4*k+3]/255
        const d=((y+Math.floor((step-size-2)/2)+Math.floor(k/size))*w+x+Math.floor((stride-2*size-5)/3)*(j+1)+j*size+k%size)*4
        for(let channel=0;channel<3;channel++)
          canvas[d+channel]=Math.round(canvas[d+channel]*(1-a)+sprite[k*4+channel]*a)
      }
    }
  }
  magick(['-size',w+'x'+h,'-depth','8','rgba:-',...flags,'PNG32:'+dir+'pairs-'+size+'.png'],canvas)
}
const report=JSON.stringify(manifest,null,2)+'\n'
writeFileSync(dir+'manifest.json',report)
console.log('PASS 27 unique pairs, deterministic rebuild, ring, alpha, padding, palette and path checks',hash(report))
