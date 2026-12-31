// Faceted rock cut on a torus. Edges are shared between variations so floors
// can mix without a repeated border. Pits and walkable ground stay quiet.
import {Ink, stamp, rgb, palette, rand} from './ink.mjs'

export function rock(colors,seed,n,fracture=0,variation=0) {
  const p=palette(colors),r=rand(seed)
  const inner=rand(seed*7+variation*8081)
  const sites=Array.from({length:n},()=>{
    const x=r(64),y=r(64),k=r(3),s=r(7)
    // Fixed features near the rim allow adjacent floors to share edges.
    if(variation && x>10 && y>10 && x<54 && y<54) {
      return [14+inner(36),14+inner(36),inner(3),inner(7)]
    }
    return [x,y,k,s]
  })
  const I=new Ink()
  for(let y=0;y<64;y++) for(let x=0;x<64;x++) {
    let d=Infinity,e=d,c
    for(const [u,v,k,s] of sites) {
      const a=(x-u+96)%64-32, b=(y-v+96)%64-32
      const t=(a+.16*(s-3)*b)**2+1.74*b*b
      if(t<d) {
        e=d;d=t;c=k+(a*(s-2)+b*3< -12?2:a+b<2?1:0)
      } else if(t<e) e=t
    }
    const crack=Math.sqrt(e)-Math.sqrt(d)
    I.dot(x,y,fracture && crack<fracture?p[5+Math.floor(3*crack/fracture)]:p[c])
  }
  return I
}

function chips(I,seed,colors) {
  const p=palette(colors),r=rand(seed*1009+81)
  for(let i=0;i<9;i++) {
    const x=6+r(50),y=5+r(53),d=r(4)+1
    I.stroke(x-d,y+1,x+1,y+1,p[0])
    I.stroke(x-d,y,x+1,y,p[1])
    I.stroke(x-d+1,y-1,x,y-1,p[2])
    if(d===4) I.dot(x-1,y-1,p[3])
  }
  return I
}

function crack(I,x,y,style) {
  const [dark,bright]=palette(style)
  for(const [dx,dy] of [[5,-6],[-7,-5],[9,6],[-2,8]]) {
    let a=x,b=y
    for(const [u,v] of [[dx,dy],[dx+Math.sign(dx)*7,dy],[dx*2+6*Math.sign(dx),dy*2+3]]) {
      I.stroke(a,b+1,x+u,y+v,bright);I.stroke(a,b,x+u,y+v,dark)
      a=x+u;b=y+v
    }
  }
  return I
}
function masonryDetail(wall,type) {
  const I=wall.copy()
  const moss=palette('142328 23402c 406338 84a846 a3ca58')
  if(type==='ooze') {
    for(const [x,h] of [[2,8],[9,14],[17,6],[34,16],[39,10],[51,12],[59,5]]) {
      I.oval(x,25,6,5,moss[1]);I.oval(x,26,3,4,moss[2])
      I.oval(x,27+h/2|0,2,h/2|0,moss[1]);I.stroke(x-1,26,x-1,25+h,moss[3])
      I.dot(x-1,25,moss[4])
    }
  } else if(type==='crypt') {
    const p=palette('191a29 3e363b 857663 af9d7f e7cba5')
    for(const [x,y] of [[13,44],[46,30],[49,56]]) {
      I.oval(x,y+1,7,6,p[0]);I.oval(x,y,6,5,p[1]);I.oval(x,y-1,5,4,p[2])
      I.oval(x-1,y-2,4,3,p[3]);I.stroke(x-3,y-4,x,y-5,p[4])
      I.stroke(x-2,y+3,x+1,y+3,p[3])
      for(const u of [-3,1]) I.oval(x+u,y,1,1,p[0])
      I.dot(x-1,y+2,p[1])
    }
  } else {
    const p=palette('171527 2b2940 423f5c 62576a 9f8562')
    for(const x of [15,48]) {
      for(let i=12;i>=0;i--) {
        const y=23+Math.round(Math.abs(i)*1.13)
        for(const s of [-1,1]) {
          const a=x+s*i
          I.stroke(a,62,a,y,p[i>10?2:0])
          I.stroke(a,y,a,y+2,p[i>10?4:3])
          if(i>0&&i<=8) I.stroke(a,y+4,a,60,p[1])
        }
      }
      I.stroke(x,24,x,30,p[4]);I.dot(x,33,p[4])
    }
  }
  return I
}

export function strata(put,masonry) {
  const run='1a2433 1e2738 202c3b 25303e 293542'
  const chipsCold='131e2c 283546 39485a 4e5d6c'
  for(let n=0;n<=4;n++) {
    const I=chips(rock('32313e 353742 393c47 3e414b 414550',42,26,0,n),n, '282b37 454958 555764 666875')
    if(n===2) crack(I,24,41,'282a38 505263')
    if(n===3) I.draw(stamp('04-highlands',6,11,{base:24,light:.59}),14)
    if(n===4) I.draw(stamp('05-crystals',7,11,{base:53,light:.53}),-17)
    put(n?'amber/cavern'+n:'cave/cave_floor_1_01',I)
  }
  for(let i=1;i<=4;i++) {
    const floor=chips(rock(run,613,20,0,i),i,chipsCold)
    if(i===2) crack(floor,28,28,'16202c 344556')
    if(i===4) {
      floor.stroke(47,16,50,13,rgb('53628a'))
      floor.stroke(50,13,57,14,rgb('3b5078'))
    }
    put('crystal_floor'+i,floor)
  }
  for(let i=0;i<6;i++) {
    const cluster=new Ink()
    cluster.oval(33,53,25,6,[16,19,39,170])
    cluster.oval(32,52,20,5,[25,25,43,223])
    cluster.draw(stamp('05-crystals',i,[58,54,59,53,48,56][i],{base:56,light:.90}))
    put('crystal_alpha'+(i+1),cluster)
  }
  // The same mountain sprite is used for grassland atlas peaks and for
  // entire solid walls on the local map. The latter sit on a bed of shale.
  const shale='303341 353948 383e4b 3a424f 404854'
  for(let i=1;i<=4;i++) {
    const I=chips(rock(shale,165,29,0,i),i,'212635 464b5c 5b6172 7e7c83')
    if(i===2) crack(I,25,29,'262c3a 4a5361')
    put('amber/shale'+i,I.copy())
    I.oval(32,55,30,7,rgb('181e2e'))
    if(i===1) put('amber/snow_fir',I.copy().draw(stamp('02-seasons',0,57,{base:57,light:.80})))
    const peak=stamp(i===4?'04-highlands':'08-crossings',i===4?0:i+5,63,
      {light:i===4?.68:.79,base:60,stretch:1.06,cool:.10})
    I.draw(peak)
    if(i===1||i===4) I.draw(stamp('04-highlands',6,21,{base:61,light:.56}),-16)
    put('amber/ridge'+i,I)
  }
  for(let i=0;i<3;i++) {
    const sand=rock('492938 532f38 633938 784339 8a4d38',912,24,0,i)
    const ooze=rock('19172c 1c1e31 202237 25293d 292f42',593,28,0,i)
    sand.draw(stamp('14-ruins',3+i,63,{light:.80,base:61,stretch:1.1,cool:.15}))
    ooze.draw(stamp('14-ruins',6+i,63,{light:.74,base:61,stretch:1.15,cool:.15}))
    put('amber/sandstone'+(i+1),sand)
    put('amber/ooze'+(i+1),ooze)
  }
  put('cracks/ground_9_01',crack(new Ink(),30,34,'151727 766860'))
  put('icefloor',crack(rock('5488ab 5d8fb1 6596b4 6da1bd 7eb1c5',906,12),37,28,'4a779d 9ccbd0'))
  const ice=rock('41688b 456f90 4f7d9d 5686a7 6090ac',906,12)
  put('amber/icewall',ice.draw(stamp('04-highlands',1,63,{base:61,stretch:1.12})))
  for(let i=1;i<=3;i++) {
    const soil=rock('183b3e 1c4240 24473e 27513f 335e3f',873,18)
    soil.oval(33,53,25,7,rgb('112934'))
    put('amber/fungus'+i,soil.draw(stamp('05-crystals',i+5,54,{base:57,light:.82})))
  }
  put('bone/bone_floor_01',chips(rock('3e323b 40343c 453a40 4c4044 514647',513,34),22,'302634 695955 817264 9d8b74'))
  for(const [key,style] of [['bone_wall_01','crypt'],['gothic_walls/gothic_wall_01','gothic'],
      ['slimed_walls/slimed_wall_01','ooze']]) put(key,masonryDetail(masonry,style))

  for(const [key,id,cell,light] of [
    ['cave/cave_wall_01','04-highlands',6,.72],
    ['amber/basalt','08-crossings',7,.65],['amber/vein','04-highlands',8,.79],
    ['sand/sand_wall_01','04-highlands',7,.88],['maze_rock','08-crossings',8,.76],
  ]) {
    const I=rock(cell===7&&id==='04-highlands'?'492938 532f38 633938 784339 8a4d38':run,912,24)
    I.draw(stamp(id,cell,64,{light,base:61,cool:.15,stretch:1.07}))
    put(key,I)
  }
}
