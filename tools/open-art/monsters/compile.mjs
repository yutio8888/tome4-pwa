// Rebuild transparent ImageGen bestiary sheets at the game's map scale.
// node tools/open-art/monsters/compile.mjs 01_void_bones [output directory]
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {join} from 'node:path'
import {fileURLToPath} from 'node:url'
import {magick, quantize, sample} from '../base_items/pixels.mjs'

const root = fileURLToPath(new URL('.',import.meta.url))
const [batch, target] = process.argv.slice(2)
if (!/^\d+_[a-z0-9_]+$/.test(batch || '')) throw Error('Specify a monster batch')
const dir = join(root,batch)
const output = target || join(root,'compiled',batch)
const json = path=>JSON.parse(readFileSync(path,'utf8'))
const atlas = json(join(dir,'atlas.json'))
const roster = json(join(root,'roster.json'))
const [cols,rows] = atlas.grid
const raw = join(dir,'raw.png')
const [width,height] = magick(['identify','-format','%w %h',raw]).toString().split(' ').map(Number)
const pixels = magick([raw,'-depth','8','rgba:-'])
const threshold = atlas.threshold ?? 135
const owner = new Int32Array(width*height)
const queue = new Int32Array(width*height)
const parts = []
if (atlas.batch!==batch || atlas.cells.length!==cols*rows || !Number.isInteger(threshold) || threshold<32 || threshold>248)
  throw Error('Invalid recipe')

// Curved tails, poles and outstretched claws often extend beyond a grid edge.
// Keep the original connected silhouettes instead of cutting at a fixed column.
for (let start=0; start<owner.length; start++) {
  if (owner[start] || pixels[4*start+3]<threshold) continue
  const id=parts.length+1
  owner[start]=id
  queue[0]=start
  let n=1, left=width, top=height, right=0, bottom=0
  for (let i=0;i<n;i++) {
    const pos=queue[i], x=pos%width, y=Math.floor(pos/width)
    left=Math.min(left,x); right=Math.max(right,x); top=Math.min(top,y); bottom=Math.max(bottom,y)
    for(let dy=-1;dy<=1;dy++) for(let dx=-1;dx<=1;dx++) {
      if (x+dx<0 || x+dx>=width || y+dy<0 || y+dy>=height) continue
      const p=pos+dy*width+dx
      if (!owner[p] && pixels[4*p+3]>=threshold) {
        owner[p]=id
        queue[n++]=p
      }
    }
  }
  const cx=(left+right+1)*cols/(2*width), cy=(top+bottom+1)*rows/(2*height)
  const cell=Math.floor(cy)*cols+Math.floor(cx)
  parts.push({id,n,left,right,top,bottom,cell})
}

function isolate(index, entry) {
  const groups=parts.filter(p=>p.cell===index).sort((a,b)=>b.n-a.n)
  const main=groups[0]
  if (!main || main.n<width*height/(cols*rows)*.025) throw Error('Missing main silhouette in cell '+index)
  const keep=groups.filter(p=>p.n>=main.n*(entry.partRatio ?? .002))
  if (keep.length>1 && keep[1].n>main.n*.2 && !entry.cluster)
    throw Error('Check multiple large silhouettes in cell '+index)
  const ids=new Set(keep.map(p=>p.id))
  const x0=Math.min(...keep.map(p=>p.left)), y0=Math.min(...keep.map(p=>p.top))
  const x1=Math.max(...keep.map(p=>p.right)), y1=Math.max(...keep.map(p=>p.bottom))
  if(x0===0 || y0===0 || x1===width-1 || y1===height-1)
    throw Error('Silhouette cropped at sheet edge in cell '+index)
  const w=x1-x0+3,h=y1-y0+3,rgba=Buffer.alloc(w*h*4)
  for(let y=y0;y<=y1;y++) for(let x=x0;x<=x1;x++) {
    const pos=y*width+x
    if(!ids.has(owner[pos])) continue
    const offset=4*((y-y0+1)*w+x-x0+1)
    pixels.copy(rgba,offset,4*pos,4*pos+3)
    rgba[offset+3]=255
  }
  return {width:w,rows:[0,h],cols:[0,w],pixels:rgba}
}

function fit(sprite, h, opts) {
  const positions=[...sprite.keys()]
  const base=Math.floor(Math.max(...positions)/64)+1
  const rise=Math.max(0,Math.round((45-opts.span)*.46))
  const bottom=opts.bottom ?? h-3-rise
  const delta=(bottom-base)*64
  const out=new Map()
  for(const [p,rgb] of sprite) {
    if(p+delta<3*64 || p+delta>=(h-3)*64 || p%64<3 || p%64>=61) throw Error('Insufficient margin for '+opts.key)
    // Preserve the source lighting, lifting deep shadows on dark dungeon floors.
    const luma=rgb[0]*.2126+rgb[1]*.7152+rgb[2]*.0722
    let tone=10+245*(luma/255)**(opts.lift ?? .8)
    const border=[-64,-1,1,64].some(d=>!sprite.has(p+d))
    if (border) tone*=opts.edge ?? .78
    const gain=Math.min(1.5,(tone+24)/(luma+24))*(opts.chroma ?? 1.1)
    out.set(p+delta,rgb.map(v=>Math.round(Math.min(255,Math.max(0,tone+(v-luma)*gain)))))
  }
  if(out.size<60) throw Error('Sparse sprite '+opts.key)
  return out
}

mkdirSync(output,{recursive:true})
const seen=new Set()
for(const [index,entry] of atlas.cells.entries()) {
  if(!entry)continue
  const {key,span,cutoff=.41,colors=23}=entry
  if(!/^[a-z0-9_-]+$/.test(key) || !roster[key] || seen.has(key))throw Error('Unknown or duplicate sprite '+key)
  seen.add(key)
  const h=roster[key].height
  if(![64,128].includes(h) || !Number.isInteger(span) || span<18 || span>h-6 || colors<10 || colors>23)
    throw Error('Invalid scale or palette for '+key)
  const samples=sample(isolate(index,entry),0,span,{cutoff,canvasHeight:h,maxWidth:58})
  const bytes=quantize(fit(samples,h,entry),colors,h)
  const png=magick(['-size','64x'+h,'-depth','8','rgba:-','-strip','png32:-'],bytes)
  writeFileSync(join(output,key+'.png'),png)
}
console.log(batch,seen.size,'sprites compiled')
