// Settlements, mountain silhouettes and interactive landmarks.
import {Ink, stamp, palette, rgb} from './ink.mjs'
import {field} from './field.mjs'
import {shade} from './canopy.mjs'

const atlasSheet='03-atlas',peaks='04-highlands',relic='07-relics',gate='08-crossings'

export function atlas(put,masonry) {
  for(const [k,name] of ['village_01','town1',null,'cave_entrance01','ruin_tower01','tower_entrance02',
    'dungeon_entrance01','large_tree_house','large_snow_tree_house'].entries()) {
    if(!name) continue
    const tall=k===4||k>=7
    put(name,stamp(atlasSheet,k,tall?92:k===0?49:58,{h:tall?128:64,stretch:tall?1.46:1,light:.97,colors:23}))
  }
  const city=new Ink(128)
  city.draw(stamp(atlasSheet,0,37,{light:.8}),-7).draw(stamp(atlasSheet,1,44,{light:.8}),65)
  city.draw(stamp(atlasSheet,2,60,{colors:23}),32)
  put('last_hope',city)

  put('underwater/subsea_cave_entrance_01',stamp(gate,3,95,{h:128,stretch:1.53}))
  put('ruin_entrance01',stamp(gate,4,57))
  put('worldmap',stamp(gate,0,57,{base:60,light:.92,stretch:.94}))
  put('amber/blocked_gate',stamp(gate,1,56,{light:.82}))
  put('amber/volcano',stamp(peaks,2,60,{base:59,light:.90}))
  for(const [i,key] of ['sealed_door','sealed_door_cracked'].entries()) {
    put(key,masonry.copy().draw(stamp(gate,i+1,55,{base:62,light:.93})))
  }

  for(const [i,[name,cell,land,size]] of [
    ['rocky_mountain',0,'leaf',62],['snow_mountain',1,'rime',63],['volcano',2,'leaf',62],
    ['golden_mountain5_1',3,'leaf',61],['low_hills',4,'leaf',55],
    ['mountain5_1',6,'leaf',62],['mountain5_2',7,'leaf',62],['mountain5_3',8,'leaf',62],
  ].entries()) {
    const I=shade(field(land,i+1),land,33,55,26)
    const light=cell===4?.68:cell<4?.89:.74
    I.draw(stamp(cell>5?gate:peaks,cell,size,{light,base:60,cool:.08}))
    put(name,I)
  }
  put('huge_rock',stamp(peaks,5,52,{base:56}))
  put('amber/scree',stamp(peaks,6,22,{base:47,light:.63}))
  put('amber/closed_cave',stamp(atlasSheet,3,58,{light:.76}).draw(stamp(peaks,6,32,{base:59,light:.75})))

  for(const [i,name] of ['altar','coffin_unopened_01_64','coffin_opened_01_64','statues/statue_01',
      'statues/angolwen_fountain','signpost','troll_stew','wooden_barricade/wooden_barricade_01','lever1_state1'].entries()) {
    const obj=stamp(relic,i,[50,55,55,57,56,45,46,58,36][i],{base:i===8?52:57,colors:22})
    put(name,i===6?shade(field('leaf',4),'leaf').draw(obj):obj)
    if(i===8) {
      // Flip the handle only. The base and its lighting are fixed.
      const on=obj.copy()
      for(let y=0;y<=37;y++) for(let x=0;x<64;x++) {
        const k=(y*64+63-x)*4
        const [r,g,b,a]=obj.bytes.subarray(k,k+4)
        on.dot(x,y,y<28&&r>1.55*g?[g,r,b+34,a]:[r,g,b,a])
      }
      put('lever1_state2',on)
    }
  }

  // Cropland and roads need their original half- and double-cell anchors.
  const farm=new Ink(), soil=palette('4c4630 67532d 96823b c6ab53')
  for(let y=6;y<=59;y+=10) for(let x=0;x<64;x++) {
    const j=y-Math.round(Math.sin(x*Math.PI/32)*1.5)
    for(let k=0;k<5;k++) farm.dot(x,j+k,soil[+(k>0)])
    if(x%5<3) farm.stroke(x,j+1,x+1,j-2,soil[x%5===0?2:3])
  }
  put('cultivation',farm)
  put('amber/cropland',field('leaf',9).draw(farm))
  const cobble=palette('423838 634d41 816646 94764d ac9367 bfaa76')
  for(const [d,name] of ['going_left','going_right','upwards'].entries()) {
    const vertical=d===2
    const I=new Ink(vertical?64:128,vertical?128:64)
    for(let n=0;n<128;n++) {
      const k=32+Math.round((d===1?-1:1)*4*Math.sin(n*Math.PI/64))
      for(let j=-9;j<=9;j++) {
        const c=(j+10)%6,t=(n+8*Math.floor((j+10)/6))%15
        const p=Math.abs(j)===9?1:c===0||t===0?2:c===1||t===1?5:3+Math.floor(n/15)%2
        I.dot(vertical?k+j:n,vertical?n:k+j,cobble[p])
      }
    }
    put('road_'+name+'_01',I)
  }
  const burned=field('frost',8)
  const c=palette('372b36 432e36 55333a 6c3934 8c412d cb5e33')
  for(let p=0;p<burned.bytes.length;p+=4) {
    burned.bytes.set(c[Math.min(4,Math.max(0,Math.floor((burned.bytes[p+1]-60)/14)))],p)
  }
  for(const [x,y] of [[18,35],[42,9],[49,50]]) {
    burned.stroke(x-3,y+1,x+2,y-1,c[0]);burned.stroke(x,y+1,x+2,y,c[4]);burned.dot(x+2,y,c[5])
  }
  put('amber/char',burned)
  burned.oval(34,55,24,5,rgb('251f2b'))
  put('burnt_tree',burned.draw(stamp('02-seasons',5,57,{light:.89})))
}
