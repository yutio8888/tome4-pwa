// The Slime Tunnels level uses an eight by sixteen display, offset (-6,-8.5)
// from its anchor at (249,15). Only the four rightmost map columns contain
// masonry. Transparent margins keep the approach and neighbouring walls clear.
import {Ink, stamp, palette, rgb, byte} from './ink.mjs'

function entrance() {
  const I=new Ink(256,512)
  const p=palette('101528 192036 232942 323951 414862 575e77 787b90 9693a0 66422d ad7338 f3c161 b3e2cb')
  function block(x,y,w,h,tone) {
    const right=x+w-1,bottom=y+h-1
    for(let j=y;j<=bottom;j++) {
      const inset=j===y||j===bottom?1:0
      I.stroke(x+inset,j,right-inset,j,p[j===y||j===bottom?0:j===y+1?tone+1:tone])
    }
    I.stroke(x,y+1,x,bottom-1,p[1])
    I.stroke(right-1,y+1,right-1,bottom-1,p[1])
    I.stroke(x+1,y+2,x+1,bottom-2,p[tone+1])
  }
  // A raised landing with eleven usable cells and a single step missing
  // in the lower left. Its risers point east, back towards the gate.
  for(let x=96;x<192;x+=8) {
    const n=(x-96)/8, start=208, end=x<128?304:336
    for(let y=start;y<end;y+=32) {
      block(x,y,8,32,n<3?3:4)
      I.stroke(x+6,y+3,x+6,y+29,p[6])
      if(n%4===3) I.stroke(x+1,y+1,x+1,y+30,p[8])
    }
    for(let k=0;k<8;k++) {
      I.stroke(x+k,252,x+k,290,p[k===0?0:k<3?8:k===7?9:2])
      for(const j of [249,292]) I.stroke(x+k,j,x+k,j+1,p[k===0?1:9])
    }
    if(n%3===1) for(let d=-6;d<=6;d++) {
      const a=x+5-Math.abs(d)
      I.stroke(a-2,271+d,a,271+d,p[10])
    }
  }
  for(let x=192;x<224;x+=16) for(let y=208;y<336;y+=16) block(x,y,16,16,2)
  for(let x=96;x<128;x+=16) for(let y=304;y<336;y+=16) block(x,y,16,16,2)
  for(const base of [208,432]) {
    const start=base-96
    for(let y=start;y<base;y+=16) for(let x=96;x<224;x+=32) {
      block(x,y,32,16,2+((x>>5)+(y>>4))%2)
      if(y>=base-32) I.stroke(x+1,y+2,x+1,y+9,p[5])
    }
    for(const [x,span,light] of [[91,107,.76],[129,123,.9],[167,106,.72]]) {
      I.draw(stamp('14-ruins',2,span,{h:128,light,base:126,colors:25}),x,base-128)
    }
    block(94,base-9,130,9,5)
    for(let x=101;x<224;x+=23) {
      I.oval(x,base-5,4,4,p[1]);I.oval(x,base-5,3,3,p[8])
      I.oval(x-1,base-6,1,1,p[10])
    }
  }
  I.draw(stamp('14-ruins',1,64,{h:128,base:122,stretch:1.45,colors:27}),168,174)
  return I
}

export function summit(put) {
  put('amber/summit',entrance())
  const altar=stamp('14-ruins',0,82,{h:128,base:121,light:.92,colors:24})
  put('amber/pedestal',altar)
  for(const [i,tone] of ['fc5541','f5ac32','36ceff','99dd5e'].entries()) {
    const orb=altar.copy(),c=rgb(tone)
    orb.oval(32,44,15,15,rgb('12172b'))
    for(let y=-13;y<=13;y++) for(let x=-13;x<=13;x++) {
      if(x*x+y*y>169) continue
      const t=Math.round(Math.hypot(x+5,y+5)/3)
      orb.dot(32+x,44+y,c.map((v,k)=>byte(v*(1.18-.130*t)+[5,8,33][k]+(t<2?79:0))))
    }
    orb.oval(27,38,3,2,rgb('f7ffef'))
    orb.dot(23,42,rgb('ffeaa1'))
    put('amber/orb'+(i+2),orb)
  }
}
