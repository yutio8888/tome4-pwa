// Pixel tools for Amber Twilight. No canvas, fonts or native drawing dependencies.
import {fileURLToPath} from 'node:url'
import {magick, sample, quantize} from '../base_items/pixels.mjs'

export const rgb = s => [...Buffer.from(s,'hex')]
export const palette = s => s.split(' ').map(rgb)
export const byte = v => Math.min(255,Math.max(0,Math.round(v)))
export const mix = (a,b,t) => a.map((v,i)=>byte(v+(b[i]-v)*t))
export const rand = seed => max => {
  seed = (Math.imul(1664525,seed)+1013904223)>>>0
  return Math.floor(seed/4294967296*max)
}

export class Ink {
  constructor(w=64,h=64,bytes=Buffer.alloc(w*h*4)) {
    this.w=w; this.h=h; this.bytes=bytes
  }
  copy() {return new Ink(this.w,this.h,Buffer.from(this.bytes))}
  dot(x,y,c) {
    if(x<0 || y<0 || x>=this.w || y>=this.h) return
    const i=(y*this.w+x)*4
    this.bytes[i]=c[0]; this.bytes[i+1]=c[1]; this.bytes[i+2]=c[2]
    this.bytes[i+3]=c[3]??255
  }
  stroke(x,y,x1,y1,c) {
    const n=Math.max(Math.abs(x-x1),Math.abs(y-y1))||1
    for(let i=0;i<=n;i++) this.dot(Math.round(x+(x1-x)*i/n),Math.round(y+(y1-y)*i/n),c)
  }
  oval(cx,cy,rx,ry,c) {
    for(let y=-ry;y<=ry;y++) {
      const d=Math.floor(rx*Math.sqrt(1-y*y/(ry*ry)))
      for(let x=-d;x<=d;x++) this.dot(cx+x,cy+y,c)
    }
  }
  draw(image,dx=0,dy=0) {
    const {bytes,w,h}=image
    for(let y=0;y<h;y++) for(let x=0;x<w;x++) {
      const i=(y*w+x)*4
      if(bytes[i+3]) this.dot(x+dx,y+dy,bytes.subarray(i,i+4))
    }
    return this
  }
}

// The sheets are original transparent designs. Find components, NOT a hard
// cut along nominal cells. An antler or spire can cross the nominal line.
const sheets=new Map()
export function sheet(id) {
  if (sheets.has(id)) return sheets.get(id)
  const n=id==='01-wood'?2:3
  const path=fileURLToPath(new URL('./sheets/'+id+'/raw.png',import.meta.url))
  const [w,h]=magick(['identify','-format','%w %h',path]).toString().split(' ').map(Number)
  const rgba=magick([path,'-depth','8','rgba:-'])
  const cells=Array.from({length:n*n},()=>[])
  const stack=new Int32Array(w*h),mask=new Int32Array(w*h)
  let serial=0
  for(let p=0;p<w*h;p++) {
    if(mask[p] || rgba[p*4+3]<140) continue
    stack[0]=p; mask[p]=++serial
    let count=1, l=w,t=h,r=0,b=0
    for(let i=0;i<count;i++) {
      const k=stack[i], x=k%w, y=Math.floor(k/w)
      l=Math.min(x,l);r=Math.max(x,r);t=Math.min(y,t);b=Math.max(y,b)
      for(let u=Math.max(0,x-1);u<=Math.min(x+1,w-1);u++) {
        for(let v=Math.max(0,y-1);v<=Math.min(y+1,h-1);v++) {
          const q=v*w+u
          if(mask[q] || rgba[q*4+3]<140) continue
          mask[q]=serial;stack[count++]=q
        }
      }
    }
    const cell=Math.floor((t+b+1)*n/(2*h))*n+Math.floor((l+r+1)*n/(2*w))
    cells[cell].push({serial,l,t,r,b,count})
  }
  const parts=cells.map((components,i)=>{
    components.sort((a,b)=>b.count-a.count)
    const group=components.filter(c=>c.count>=components[0].count*.003)
    if(!group.length || group[0].count<w*h/(n*n)*.025) throw Error('Empty cell '+id+'/'+i)
    const include=new Set(group.map(c=>c.serial))
    const l=Math.min(...group.map(c=>c.l)),t=Math.min(...group.map(c=>c.t))
    const r=Math.max(...group.map(c=>c.r)),b=Math.max(...group.map(c=>c.b))
    if(l<1 || t<1 || r>=w-1 || b>=h-1) throw Error('Clipped art '+id+'/'+i)
    const width=r-l+3,height=b-t+3,pixels=Buffer.alloc(width*height*4)
    for(let y=t;y<=b;y++) for(let x=l;x<=r;x++) {
      const s=y*w+x, d=((y-t+1)*width+x-l+1)*4
      if(include.has(mask[s])) {
        rgba.copy(pixels,d,s*4,s*4+3)
        pixels[d+3]=255
      }
    }
    return {pixels,width,cols:[0,width],rows:[0,height]}
  })
  sheets.set(id,parts)
  return parts
}

// Anchor by the foot, keep the light on the upper left. The canopy and
// mineral faces must be quieter than a player or a glowing item.
export function stamp(id,cell,span,{h=64,base=h-4,light=1,stretch=1,colors=21,tint,cool=0,edge=.84}={}) {
  const src=sheet(id)[cell]
  const sprite=sample(src,0,span,{canvasHeight:h,maxWidth:60})
  const y0=Math.floor(Math.min(...sprite.keys())/64)
  const y1=Math.floor(Math.max(...sprite.keys())/64)
  const out=new Map()
  const rise=Math.min(base-2, Math.round((y1-y0)*stretch))
  for(let j=0;j<=rise;j++) {
    const row=y1-Math.round(j*(y1-y0)/rise)
    for(let x=0;x<64;x++) {
      const p=row*64+x, c=sprite.get(p)
      if(!c) continue
      const y=.213*c[0]+.715*c[1]+.072*c[2]
      const gain=light*(1-cool*y/255)
      let color=c.map((v,i)=>byte(v*gain+[6,9,17][i]*(1-gain)))
      if(tint) color=tint(color)
      if(edge && [-64,-1,1,64].some(d=>!sprite.has(p+d))) color=mix([9,16,34],color,edge)
      out.set((base-j)*64+x,color)
    }
  }
  if (!out.size) throw Error('No pixels '+id+'/'+cell)
  return new Ink(64,h,quantize(out,colors,h))
}
