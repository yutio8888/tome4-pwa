import {Ink, palette, rand, rgb} from './ink.mjs'
import {rock} from './strata.mjs'

const currents={
  shallows:'153b52 17465a 1a5263 1d6170 247183 3a8d94 66aead 9ecebf',
  ocean:'10223d 112b49 143651 183f5b 1a4b66 225a75 316c86 578e9c',
  poison:'1c3029 293b2c 314b33 3f6236 527a38 759341 9bb34b cedf68',
  fen:'182c36 1e3539 223e3d 294943 345649 466953 617c54 8e9757',
  winter:'3e6288 4b7699 5889a7 6b9db6 7fb0c7 98bdd1 b7d0da ebece2',
}
function water(type,index) {
  const I=new Ink(),p=palette(currents[type]),r=rand(318+index*961)
  for(let y=0;y<64;y++) for(let x=0;x<64;x++) {
    const u=x*Math.PI/32,v=y*Math.PI/32
    const t=Math.sin(u*.5)*Math.sin(v*.5)
    const drift=Math.sin(3*v-u+index*1.7)*t*1.5
    const value=.51*Math.sin(v*5+.64*Math.cos(u*2)+drift)
      +.34*Math.sin(v*3+u+drift)+.42*Math.sin(v*8-2*u+index*2.2)*t
    I.dot(x,y,p[Math.round(2+value)])
  }
  for(let i=0;i<19;i++) {
    const x=r(49)+2,y=r(55)+4,w=5+r(7),k=i<16?3+r(2):5+(i%2)
    I.stroke(x,y,x+w-3,y,p[k])
    I.stroke(x+w-3,y-1,x+w,y-1,p[k-1])
    I.stroke(x+2,y+1,x+w-2,y+1,p[k-3])
    if(i%4===0) I.stroke(x+5,y+3,x+w+1,y+3,p[k])
  }
  if(type==='fen'&&index>1) {
    const x=r(38)+12,y=r(38)+14
    for(const [u,v,a] of [[x,y,6],[x-6,y-6,4],[x+7,y+5,3]]) {
      I.oval(u,v+1,a,2,p[0]);I.oval(u,v,a,2,p[5])
      I.stroke(u-a+1,v-1,u+2,v-1,p[6])
      I.stroke(u,v,u+a,v+1,p[2])
    }
  }
  return I
}

export function rivers(put) {
  for(const [name,type] of [['water_grass_5_1','shallows'],['ocean_water_grass_5_1','ocean'],
        ['poisoned_water_01','poison'],['frozen_sea','winter']]) {
    put(name,water(type,0))
    if(type==='winter') continue
    for(let i=1;i<=3;i++) put('amber/'+type+i,water(type,i))
  }
  for(let i=1;i<=7;i++) put('misc_bog'+i,water('fen',i))
  const foam=water('shallows',9)
  for(const [x,y,r] of [[26,32,12],[41,39,7],[40,18,5]]) {
    const colors=palette('70c1bf d6ede0 a3d6d2')
    for(let i=0;i<48;i++) {
      const t=i*Math.PI/24
      foam.dot(x+Math.round(Math.cos(t)*r),y+Math.round(Math.sin(t)*r),colors[i<27?0:2])
    }
    foam.oval(x-(r>>1),y-(r>>1),2,1,colors[1])
  }
  put('amber/bubbles',foam)

  for(let i=0;i<5;i++) {
    const ooze=rock('183b3e 1c4240 24473e 27513f 335e3f',873,18,0,i)
    const r=rand(89+i*721)
    for(let j=0;j<i%3;j++) {
      const x=11+r(41), y=11+r(41), w=3+r(6)
      ooze.oval(x,y+1,w,w>>1,rgb('153932'));ooze.oval(x,y,w,w>>1,rgb('4e753f'))
      ooze.stroke(x-w+3,y-1,x-1,y-(w>>1)+1,rgb('96aa54'))
    }
    put(i?'amber/slime'+i:'slime/slime_floor_01',ooze)
    put(i?'amber/cobble'+i:'stone_road1',
      rock('574c48 605753 685d56 78685a 817463 423b3c 47403d 574c48',419,50,2.2,i))
  }
  put('lava_floor',rock('742e32 863231 953f31 a8422e c0542d ffe176 ff9b3c e66231',307,19,4))

  const I=rock('101324 14162a 17182d 1a1a32 1e1b37',50,9)
  const stars=rand(735)
  for(let i=0;i<16;i++) I.dot(stars(64),stars(64),rgb(i%3?'494169':'806999'))
  put('void_chasm',I)
}
