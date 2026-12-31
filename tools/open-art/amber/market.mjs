// Guild symbols and trap markers. Use the bottom of the actual sampled
// icon as the pivot. A wide bow should be centred like a tall staff.
import {stamp, Ink, rgb} from './ink.mjs'

function centre(sprite,y) {
  let t=sprite.h,b=0
  for(let i=3;i<sprite.bytes.length;i+=4) if(sprite.bytes[i]) {
    const row=Math.floor(i/(4*sprite.w))
    t=Math.min(t,row); b=Math.max(b,row)
  }
  return Math.round(y-(t+b)*.5)
}

export function market(put) {
  const guilds=['09-sundries','10-guilds','11-market']
  for(const [i,name] of ['shop_door','shop_door2','shop_door_barred'].entries()) {
    put('store/'+name+'.png',stamp(guilds[2],3+i,60,{base:63,colors:25,light:.92}))
  }
  const frames=[6,7,8].map(cell=>stamp(guilds[2],cell,58,{base:60,colors:19,light:.84}))
  const sign=(name,index,frame)=>{
    const icon=stamp(guilds[Math.floor(index/9)],index%9,frame===1?31:33,{colors:19})
    put('store/'+name+'.png',frames[frame].copy().draw(icon,0,centre(icon,frame===1?38:37)))
  }
  const shops=['alchemist','arcane_cloth','armory','axesmith','bows','bows_slings','herbalist',
    'jewelry','knives','library','macesmith','rings','runemaster','staves','staves_wands',
    'swordsmith','tailor','tanner','trainer','urthols_emporium','utility_store']
  for(const [i,name] of shops.entries()) {
    sign('shop_sign_'+name,i,[0,1,9,12,13,14,19].includes(i)?2:0)
  }
  for(const [name,i] of Object.entries({bow:4,leather:17,leaves:6,mace:10,plate:2,sword:15})) {
    sign('tree_'+name+'_sign',i,1)
  }
  const traps=['disturbed_pocket_of_time','poison_vines01','trap_acid_blast_01','trap_beartrap_01',
    'trap_bomb_01','trap_caltrops_01','trap_fire_rune_01','trap_frost_rune_01','trap_ground_spikes_01',
    'trap_intruder_alarm_01','trap_lightning_rune_02','trap_pitfall_pit','trap_poison_blast_01',
    'trap_pressure_plate_01','trap_slippery_rocks_01','trap_spiderweb_01_64','trap_teleport_01','trap_water_jet_01']
  for(const [i,name] of traps.entries()) {
    // Foreshortening and a contact shadow separate floor traps from pickups.
    const size=[44,53,45,50,42,44,46,46,45,43,46,57,46,48,46,60,46,49][i]
    const object=[1,4,8,9,17].includes(i)
    const icon=stamp(i<9?'12-snares':'13-perils',i%9,size,{
      stretch:object?.91:i===15?.94:.79,light:i===15?1:.94,colors:21,
    })
    const tile=new Ink()
    if(i!==15) tile.oval(33,44,Math.floor(size*.42),6,[...rgb('161729'),125])
    tile.draw(icon,0,centre(icon,object?31:34))
    put('trap/'+name+'.png',tile)
  }
}
