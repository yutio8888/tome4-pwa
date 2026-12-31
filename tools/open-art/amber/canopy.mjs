import {Ink, stamp, palette} from './ink.mjs'
import {field} from './field.mjs'

const wood='01-wood',season='02-seasons',herbs='06-bracken'
const washes={
  leaf: '20463f 173832 102931',
  ochre:'533e34 3c2c31 201e28',
  rime: '8099ac 607b98 364765',
  frost:'2e4159 243449 152338',
  old:  '193638 112831 0d1d29',
  fern: '163f3a 123234 0e2530',
  dune: 'a47147 835340 532d32',
  sand: '835943 674339 502b33',
}

export function shade(I,type,x=34,y=54,r=23) {
  const p=palette(washes[type])
  I.oval(x,y,r+3,7,p[0]);I.oval(x+7,y-2,r-5,6,p[0])
  I.oval(x-1,y,r,5,p[1]);I.oval(x+1,y,r-8,3,p[2])
  return I
}

export function canopy(put) {
  // The common tree is an opaque grid tile. Distant and tall trees are
  // separate sprites used above an existing ground, including on the atlas.
  const rows=[
    ['tree',wood,0,'leaf',57,.81],
    ['tree_oak',wood,1,'leaf',59,.78],
    ['amber/cedar',wood,2,'leaf',53,.75],
    ['amber/birch',wood,3,'leaf',53,.78],
    ['amber/fir',wood,0,'leaf',48,.74],
    ['amber/linden',wood,1,'leaf',47,.80],
    ['autumn_tree',season,3,'ochre',58,.86],
    ['amber/golden',season,4,'ochre',55,.82],
    ['snowy_tree',season,0,'rime',57,.95],
    ['amber/snow_birch',season,1,'rime',56,.95],
    ['amber/ice_pine',season,2,'rime',58,.89],
    ['tree_dead','08-crossings',5,'leaf',51,.73],
    ['tree_mossy',season,6,'leaf',58,.79],
    ['amber/cypress',season,6,'fern',54,.75],
    ['palmtree',season,7,'dune',55,.85],
    ['amber/canopy',season,8,'fern',58,.80],
    ['amber/old_oak',wood,1,'old',59,.74],
    ['amber/old_willow',season,6,'old',58,.75],
    ['amber/old_cedar',wood,2,'old',55,.71],
    ['amber/old_yew',wood,3,'old',53,.72],
    ['amber/old_fir',wood,0,'old',53,.70],
  ]
  for(const [k,[name,id,cell,kind,span,light]] of rows.entries()) {
    const I=shade(field(kind,k+2),kind,34,54,span>52?22:17)
    const tint=name==='tree_dead'?([r,g,b])=>[r*.72+g*.28,g*.9+r*.1,b*.73+g*.27]:undefined
    const tree=stamp(id,cell,span,{light,cool:.17,base:58,tint,stretch:name==='amber/fir'?1.13:1})
    if([0,1,4,7,10,13].includes(k)) I.draw(stamp(herbs,4,14,{light:.49,base:57}),-17,0)
    I.draw(tree)
    if(k===3 || k===5) I.draw(stamp(herbs,8,12,{light:.66,base:58}),14,0)
    put(name,I)
  }
  for(let i=0;i<9;i++) {
    const kind=i===8?'old':'leaf'
    const I=shade(field(kind,i+11),kind)
    const size=[57,59,51,58,50,58,49,55,60][i]
    const shift=[-2,0,3,1,-4,0,-3,1,0][i]
    I.draw(stamp('15-thicket',i,size,{light:i===8?.73:.77,cool:.22,base:58,colors:22}),shift)
    put('amber/grove'+(i+1),I)
  }
  for(const [key,id,cell] of [
    ['small_tree_summer',wood,1],['tall_oak_summer',wood,1],['tall_pine_summer',wood,0],
    ['small_tree_autumn',season,4],['tall_autumn',season,3],
    ['small_pine_winter',season,0],['tall_pine_winter',season,0],['tall_elm_winter',season,1],
    ['dark_snow_small',season,2],['dark_snow_tall',season,2],
    ['palm_alpha',season,7],['palm_tall',season,7],
    ['swamp_small',season,6],['swamp_tall',season,6],
    ['jungle_tree_alpha',season,8],['jungle_tree_tall',season,8],
    ['small_tree_burnt',season,5],['tall_burnt',season,5],['jungle_plant_alpha',herbs,4],
  ]) {
    const tall=key.includes('tall')
    put('trees/'+key,stamp(id,cell,tall?92:key==='jungle_plant_alpha'?33:49,{
      h:tall?128:64,light:.86,cool:.12,stretch:tall?1.52:1,
    }))
  }
  for(let i=0;i<6;i++) {
    put('flower_0'+(i+1),stamp(herbs,i,24+i%3*2,{base:48,light:.89}))
  }
  for(let i=0;i<7;i++) {
    const cell=i%3+6,dx=[0,-4,5,-10,4,3,0][i]
    const image=stamp(herbs,cell,[21,18,19,16,22,24,15][i],{base:41+(i*7)%12,light:.87})
    put('mushroom_0'+(i+1),new Ink().draw(image,dx))
  }
  const flowers=field('leaf',13)
  flowers.draw(stamp(herbs,0,18,{base:43,light:.82}),-7)
  flowers.draw(stamp(herbs,3,12,{base:31,light:.8}),8)
  put('flower',flowers)
  for(const [i,key] of ['poppies','bluebells','orchids'].entries()) {
    const bed=field('leaf',i+4)
    bed.draw(stamp(herbs,i+1,18,{base:40,light:.85}),i===0?6:-4)
    bed.draw(stamp(herbs,4,13,{base:45,light:.64}),i===0?-8:9)
    put('amber/'+key,bed)
  }
  for(const [index,name] of ['dreamy','gloomy','slimy'].entries()) {
    for(const tall of [false,true]) {
      put('mushrooms/'+(tall?'tall':'small')+'_'+name+'_mushroom',
        stamp('05-crystals',index+6,tall?82:49,{h:tall?128:64,stretch:tall?1.38:1,light:.89}))
    }
  }
}
