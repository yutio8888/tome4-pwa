// Shared RGBA atlas reader, center-weighted sampling and palette reduction.
import {execFileSync} from 'node:child_process'

const tc = new Set('f49ac1 3f0016 55002a 690039 7b0045 8c0051 9e005d b10069 c30074 d6007f ec008c ee3d96 ef5ba1 f172ac f287b6 f6adcd f8c1d9 fad5e5 fde9f1'.split(' '))
export const magick = (args, input) => execFileSync('magick', args, {input, maxBuffer: 12*1024*1024})

// Ignore nearly transparent fringes when measuring each item. Sample only the marked cell.
export function sample(sheet, cell, span, {breadth=1, square=false, cutoff=.48, fit=false, angle=0, canvasHeight=64, maxWidth=64}={}) {
  const {width,rows,pixels,cols=[0,width/2,width]} = sheet
  const col = cell % (cols.length-1), row = Math.floor(cell/(cols.length-1))
  const x0 = cols[col], x1 = cols[col+1], y0 = rows[row], y1 = rows[row+1]
  let left=x1, top=y1, right=x0, bottom=y0
  for(let y=y0;y<y1;y++) for(let x=x0;x<x1;x++) {
    if(pixels[(y*width+x)*4+3]<128) continue
    left=Math.min(left,x); top=Math.min(top,y); right=Math.max(right,x); bottom=Math.max(bottom,y)
  }
  if(left<=x0 || right>=x1-1 || top<=y0 || bottom>=y1-1 || left>=right || top>=bottom)
    throw Error('Missing or clipped sprite in cell '+cell)
  // A wide axe bit can make a straight haft oblique even in a square crop.
  // Rotate clockwise in source space, then fit the actual opaque silhouette
  // without stretching it. Do a single inverse-map sample, no intermediate PNG.
  if (!Number.isFinite(angle) || Math.abs(angle)>180 || (angle && square))
    throw Error('Invalid rotation or conflicting square fit for cell '+cell)
  const c=Math.cos(angle*Math.PI/180), s=Math.sin(angle*Math.PI/180)
  const scale = Math.max(Math.max(right-left+1,bottom-top+1)/span,(right-left+1)/maxWidth)
  const w = square || angle ? span : Math.round((right-left+1)/scale)
  const h = square || angle ? span : Math.round((bottom-top+1)/scale)
  let dx=angle ? 1 : (right-left+1)/w, dy=angle ? 1 : (bottom-top+1)/h
  let cx=(left+right)/2, cy=(top+bottom)/2
  if(angle || (fit && breadth !== 1)) {
    // Expansion across a diagonal shaft can push the crown past the
    // original crop. Fit the transformed silhouette before sampling.
    let u0=Infinity, u1=-Infinity, v0=Infinity, v1=-Infinity
    for(let y=top;y<=bottom;y++) for(let x=left;x<=right;x++) {
      if(pixels[(y*width+x)*4+3]<128) continue
      const a=(x-cx)/dx, b=(y-cy)/dy
      const u=c*a-s*b, v=s*a+c*b, shift=(u+v)*(breadth-1)/2
      u0=Math.min(u0,u+shift); u1=Math.max(u1,u+shift)
      v0=Math.min(v0,v+shift); v1=Math.max(v1,v+shift)
    }
    // Include the projected width of one source pixel in the bounds.
    const k=(breadth-1)/2
    const du=Math.abs(c+k*(c+s))+Math.abs(-s+k*(c-s))
    const dv=Math.abs(s+k*(c+s))+Math.abs(c+k*(c-s))
    const extra=(1/dx+1/dy)*k
    const zoom=angle ? Math.max(u1-u0+du,v1-v0+dv)/span
      : Math.max((u1-u0+1/dx+extra)/w, (v1-v0+1/dy+extra)/h)
    const u=(u0+u1)/2, v=(v0+v1)/2, undo=(u+v)*(1-1/breadth)/2
    cx+=(c*(u-undo)+s*(v-undo))*dx; cy+=(c*(v-undo)-s*(u-undo))*dy
    dx*=zoom; dy*=zoom
  }
  const out = new Map()
  for(let y=0; y<h; y++) for(let x=0; x<w; x++) {
    // Fit diagonal tools to the square grid. Give a slim shaft enough width
    // to survive the second reduction to a 32 px inventory image.
    const offset=(x+y-(w+h-2)/2)*(1-1/breadth)/2
    const a=x-(w-1)/2-offset, b=y-(h-1)/2-offset
    const sx=cx+(c*a+s*b)*dx, sy=cy+(c*b-s*a)*dy
    let alpha=0, weight=0
    const rgb=[0,0,0]
    // A narrow center-weighted footprint preserves tiny edge highlights and finger joints.
    for(let v=-4;v<=4;v++) for(let u=-4;u<=4;u++) {
      const px=Math.round(sx+u*dx/9), py=Math.round(sy+v*dy/9)
      if(px<left || px>right || py<top || py>bottom) continue
      const pos=(py*width+px)*4
      const a=pixels[pos+3]/255
      const wt=a*(5-Math.abs(u))*(5-Math.abs(v))
      alpha+=a; weight+=wt
      for(let i=0;i<3;i++) rgb[i]+=pixels[pos+i]*wt
    }
    if(alpha/81>=cutoff) out.set((y+Math.floor((canvasHeight+1-h)/2))*64+x+Math.floor((64-w)/2),rgb.map(v=>Math.round(v/weight)))
  }
  return out
}

// Quantize in OKLab. Start with the extremes so a very small highlight survives.
function lab(rgb) {
  const [r,g,b]=rgb.map(v=>v<=10 ? v/3294.6 : ((v/255+0.055)/1.055)**2.4)
  const l=Math.cbrt(.4122214708*r+.5363325363*g+.0514459929*b)
  const m=Math.cbrt(.2119034982*r+.6806995451*g+.1073969566*b)
  const s=Math.cbrt(.0883024619*r+.2817188376*g+.6299787005*b)
  return [.2104542553*l+.793617785*m-.0040720468*s,1.9779984951*l-2.428592205*m+.4505937099*s,.0259040371*l+.7827717662*m-.808675766*s]
}
function distance(a,b) {return (a[0]-b[0])**2+1.7*((a[1]-b[1])**2+(a[2]-b[2])**2)}
function nearest(v, centers) {
  let best=0
  for(let j=1;j<centers.length;j++) if(distance(v,centers[j])<distance(v,centers[best])) best=j
  return best
}
export function quantize(sprite,ncolors,canvasHeight=64) {
  const colors=[...sprite.values()]
  const labs=colors.map(lab)
  const darkest=labs.reduce((a,b)=>a[0]<b[0]?a:b)
  const centers=[darkest]
  while(centers.length<ncolors) {
    let best, error=0
    for(const v of labs) {
      const d=distance(v,centers[nearest(v,centers)])
      if(d>error) {error=d;best=v}
    }
    if(!best || error<.0006) break
    centers.push(best)
  }
  let groups, palette
  for(let step=0;step<8;step++) {
    groups=labs.map(v=>nearest(v,centers))
    const sums=centers.map(()=>[0,0,0,0])
    groups.forEach((g,i)=>{
      for(let ch=0;ch<3;ch++) sums[g][ch]+=colors[i][ch]
      sums[g][3]++
    })
    palette=sums.map(([r,g,b,n])=>[r,g,b].map(v=>Math.round(v/(n||1))))
    palette.forEach((rgb,i)=>{if(sums[i][3]) centers[i]=lab(rgb)})
  }
  const bytes=Buffer.alloc(64*canvasHeight*4)
  let i=0
  for(const pos of sprite.keys()) {
    const rgb=palette[groups[i++]]
    if(tc.has(Buffer.from(rgb).toString('hex'))) throw Error('Forbidden TC magenta in source palette')
    bytes.set([...rgb,255],pos*4)
  }
  return bytes
}
