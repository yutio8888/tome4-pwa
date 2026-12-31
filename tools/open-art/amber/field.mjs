// A field of irregular, low-contrast clusters. Only the shapes crossing a
// tile boundary are reused. A common interior is very visible at map scale.
import {Ink, palette, rand, mix} from './ink.mjs'

const fields={
  leaf: '23433e 295046 2d5849 335f4a 38664a 406f4c 508352 679455 9aa75c',
  ochre:'443737 594537 654d36 705638 795f39 87693a 9a7537 b38742 d6913d',
  rime: '4c6787 68869e 819fb2 91acbb 9ab7c4 a7c2cb bbd2d7 d6dedb ffeac7',
  frost:'222e49 2d3e56 374d62 42586b 4a6273 556d7d 658395 7496a7 a9c4cb',
  old:  '152d32 1a3937 204139 25493e 2c503f 365b45 496c4d 648552 96a351',
  fern: '113337 174441 1a5347 20594c 24644f 2e7054 468154 6a9349 96ad53',
  dune: '704939 895b42 a46c48 b37c50 bc8959 c79563 d7ab73 e5bd80 f6d49a',
  sand: '664436 765242 855e47 92694d a37754 ad8359 b78b61 cb9d67 deb777',
}
const tuft=[
  ['  *      ','  /  *  *','* +  / */',' /+ ///  ','  +++/ - ',' --- --  '],
  ['    * ','*  /  ',' //   ',' + -  ','---   '],
  [' *    *  ',' /  */  *',' +  /  / ',' + // /  ','  +++/  -',' --- --- '],
  ['*     ',' /  * ',' + /  ',' --   '],
]
const fallen=['   *  ','  **/ ',' /**  ',' /--  ','-     ']
function bed(type,p,seed) {
  const I=new Ink()
  const dune=type==='sand'||type==='dune',snow=type==='frost'||type==='rime'
  const rim=rand(dune?192:958),rng=rand(435+seed*7919)
  const muted=p.map(c=>mix(p[3],c,.45))
  const wrap=(x,y,c)=>I.dot(x&63,y&63,c)
  for(let y=0;y<64;y++) for(let x=0;x<64;x++) I.dot(x,y,p[3])
  for(const boundary of [true,false]) {
    const r=boundary?rim:rng
    for(let i=0;i<82;i++) {
      const a=r(64),b=r(64),w=r(11)+4,h=r(dune?3:6)+2
      const k=[2,2,3,3,3,4,4][r(7)]
      const slope=(r(7)-3)*.36
      if(boundary !== (a<w+h+1||a>62-w-h||b<=h||b>=63-h)) continue
      for(let j=-h;j<=h;j++) {
        const v=Math.round(w*(1-j*j/(h*h+1)))
        const dx=Math.round(slope*j)+a
        for(let x=-v;x<=v;x++) wrap(x+dx,b+j,boundary?muted[k]:p[k])
      }
    }
  }
  for(let i=0;i<35;i++) {
    const x=1+rng(62),y=1+rng(62), k=rng(2)?4:2,w=rng(6)+3,h=1+rng(3)
    for(let j=-h;j<=h;j++) {
      const v=w-Math.floor(Math.abs(j)*1.2)
      for(let a=-v;a<=v;a++) {
        const u=x+a+j,b=y+j
        if(u>0&&u<63&&b>0&&b<63) I.dot(u,b,u<4||u>59||b<4||b>59?muted[k]:p[k])
      }
    }
  }
  for(let i=0;i<33;i++) {
    const a=rng(53)+1,b=rng(58)+1,k=[2,3,4,4,5][rng(5)],n=rng(5)+3
    const slope=rng(3)-1
    for(let j=0;j<n;j++) {
      const x=a+j, y=b+Math.floor((n+slope*j)/(dune||snow?7:4))
      wrap(x,y,p[k])
      if(j>1 && j<n-2) wrap(x,y+1,p[k-1])
    }
  }
  return I
}

export function field(type,seed) {
  const p=palette(fields[type]),I=bed(type,p,seed)
  const rng=rand(271+seed*3179)
  const snowy=type==='frost'||type==='rime'
  const dry=type==='dune'||type==='sand'
  const autumn=type==='ochre'
  const marks=(mx,my,shape,light)=>{
    const ink={'-':p[light-5],'+':p[light-3],'/':p[light-1],'*':p[light]}
    for(const [j,row] of shape.entries()) {
      for(let i=0;i<row.length;i++) if(ink[row[i]]) I.dot(mx+i,my+j,ink[row[i]])
    }
  }
  for(let i=0;i<14;i++) {
    const x=4+rng(52),y=4+rng(53),w=1+rng(5)
    I.stroke(x,y,x+w,y,p[2]);I.stroke(x+1,y-1,x+w,y-1,p[rng(2)+4])
  }
  if(snowy || dry) {
    for(let i=0;i<4;i++) {
      const x=7+rng(44),y=5+rng(51),w=3+rng(7)
      I.stroke(x,y,x+w,y-1,p[5])
      I.stroke(x+w-1,y-2,x+w+3,y-2,p[4])
      I.stroke(x+1,y+1,x+w-3,y+1,p[2])
      I.dot(x+w+2,y-3,p[6])
    }
    if(seed%5===1) marks(5+rng(45),6+rng(46),tuft[3],6)
  } else {
    const n=seed%7===0?2:3+rng(5)
    for(let i=0;i<n;i++) {
      const x=3+rng(49),y=3+rng(52),k=rng(4)
      marks(x,y,tuft[k],rng(2)+5+(i===1?1:0))
    }
    if(autumn) {
      for(let i=0;i<3;i++) marks(5+rng(46),5+rng(48),fallen,7+rng(2))
    }
    if(seed%5===2) {
      // A tiny cluster of seed heads, far below item highlight values.
      const x=7+rng(39),y=7+rng(45)
      for(const [dx,dy] of [[0,0],[6,-3],[8,0]]) {
        I.stroke(x+dx,y+dy,x+dx-1,y+dy+3,p[2])
        I.dot(x+dx+1,y+dy,p[7]);I.dot(x+dx,y+dy,p[8])
      }
    }
  }
  return I
}

export function grass(put) {
  for(const [season,kind] of [['','leaf'],['autumn_','ochre'],['snowy_','rime']]) {
    for(let i=1;i<=(season?14:16);i++) {
      const I=field(kind,i)
      if(!season) {
        // Four low/high corner samples yield 16 windblown, matching
        // patches. The map draws the same corner value on adjacent tiles.
        const corners=[0,1,2,3].map(k=>((i-1)>>k)&1)
        const smooth=a=>a*a*(3-2*a)
        for(let y=0;y<64;y++) for(let x=0;x<64;x++) {
          const u=smooth(x/63),v=smooth(y/63)
          const a=corners[0]*(1-u)+corners[1]*u
          const b=corners[2]*(1-u)+corners[3]*u
          const t=Math.round((a*(1-v)+b*v)*4)-2
          const q=(y*64+x)*4
          I.bytes[q]+=t*3;I.bytes[q+1]+=t*2;I.bytes[q+2]-=t
        }
      }
      put(i>14?'amber/glade'+i:'grass/'+season+'grass_main_'+String(i).padStart(2,'0'),I)
    }
  }
  for(const [name,kind] of Object.entries({grass:'leaf',snowy_grass:'rime','grass/dark_grass_main_01':'old',
     jungle_grass:'fern',frozen_ground:'rime',sandfloor:'dune','sand/sand_floor_01':'sand'})) {
    put(name,field(kind,21))
  }
  for(const [kind,n] of [['old',5],['dune',3],['sand',3],['fern',3]]) {
    for(let i=1;i<=n;i++) put('amber/'+kind+i,field(kind,i))
  }
}
