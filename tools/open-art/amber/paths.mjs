// Grass verges for the ordinary (non NicerTiles) forest roads. Bit order
// clockwise from north. Two diagonals cover tracks with no cardinal links.
import {rgb, rand} from './ink.mjs'
import {field} from './field.mjs'
import {rock} from './strata.mjs'

const paving='5b5146 655c51 716457 7d705c 897b64 463f37 4b493d 605a46'
const earth='835f46 8f6b48 99774e a07b50 a88454'
function pathDistance(x,y,mask) {
  if(mask===16) return Math.abs(x-y)/Math.SQRT2
  if(mask===17) return Math.abs(x+y)/Math.SQRT2
  let d=Math.hypot(x,y)
  if((x>0 && mask&2)||(x<0 && mask&8)) d=Math.min(d,Math.abs(y))
  if((y>0 && mask&4)||(y<0 && mask&1)) d=Math.min(d,Math.abs(x))
  return d
}
export function paths(put) {
  for(const kind of ['road','path']) for(let mask=0;mask<18;mask++) {
    const stone=kind==='road', rng=rand(mask*337+154)
    const I=field('leaf',mask+5), ground=rock(stone?paving:earth,263,stone?45:22,stone?1.65:0,mask)
    for(let y=0;y<64;y++) for(let x=0;x<64;x++) {
      const a=x-31.5,b=y-31.5
      const d=pathDistance(a,b,mask)
      const border=20+2*Math.sin(Math.PI*(x+y*3)/32)+1.7*Math.cos(Math.PI*(5*x-y)/32)
      if(d<border) {
        const q=(y*64+x)*4
        if(d>border-1.3) I.dot(x,y,rgb('434c39'))
        else if(d>border-3) I.dot(x,y,rgb(stone?'575340':'6c573d'))
        else I.dot(x,y,ground.bytes.subarray(q,q+4))
      }
    }
    const edge=rgb('344333'), small=rgb(stone?'696253':'836341')
    for(let k=0;k<54;k++) {
      const x=rng(56)+4,y=rng(58)+3
      const d=pathDistance(x-32,y-32,mask)
      if(d<16||d>27) continue
      if(k%3===1) {
        I.stroke(x-1,y+1,x+2,y-1,rgb('385237'))
        I.stroke(x-2,y-1,x,y,rgb('516b39'))
      } else {
        const w=1+rng(3)
        I.stroke(x-w,y+1,x+1,y+1,edge)
        I.stroke(x-w,y,x+1,y,small)
        I.stroke(x-w+1,y-1,x,y-1,rgb(stone?'92856b':'ad8859'))
      }
    }
    put('amber/'+kind+mask,I)
  }
}
