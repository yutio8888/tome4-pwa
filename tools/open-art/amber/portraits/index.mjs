// Amber Twilight dialogue art. The last source tile is an unused victory study.
import {fileURLToPath} from 'node:url'
import {magick,quantize} from '../../base_items/pixels.mjs'

export const layouts = [
  [1254,1254,4,4,[
    'cornac_female','cornac_male','dwarf_female','dwarf_male',
    'ghoul_female','ghoul_male','halfling_female','halfling_male',
    'higher_female','higher_male','shalore_female','shalore_male',
    'skeleton_female','skeleton_male','thalore_female','thalore_male']],
  [1254,1254,3,3,[
    'antimagic','derth_attack_over','half_dead_lumberjack',
    'humanoid_dwarf_norgan','humanoid_elf_high_chronomancer_zemekkys','humanoid_elf_limmir_the_jeweler',
    'humanoid_halfling_protector_myssil','humanoid_human_apprentice_mage','humanoid_human_assassin_lord']],
  [1254,1254,3,3,[
    'humanoid_human_high_sun_paladin_aeryn','humanoid_human_linaniil_supreme_archmage','humanoid_human_lost_merchant',
    'humanoid_human_necromancer','humanoid_human_tannen','humanoid_naga_slasul',
    'humanoid_orc_golbug_the_destroyer','humanoid_shalore_grand_corruptor','the_master']],
  [1536,1024,3,2,[
    'dragon_water_ukllmswwik_the_wise','humanoid_yeek_yeek_wayist','unknown',
    'shop_urthol_s_wondrous_emporium','win']]
]

const side=116, inset=6
const clamp=v=>Math.max(0,Math.min(255,Math.round(v)))
// Read only the interior of this cell. Derive each tap from integer endpoints
// so that half-pixel seams (1254/4) never get shared across adjacent tiles.
export function sampleCell(raw,[w,h,n,m],cell) {
  const col=cell%n,row=Math.floor(cell/n)
  const x0=Math.ceil(w*col/n)+3, x1=Math.floor(w*(col+1)/n)-3
  const y0=Math.ceil(h*row/m)+3, y1=Math.floor(h*(row+1)/m)-3
  const taps=(i,start,end)=>Array.from({length:5},(_,k)=>
    start+Math.floor((10*i+2*k+1)*(end-start)/(10*side)))
  const xx=Array.from({length:side},(_,i)=>taps(i,x0,x1))
  const yy=Array.from({length:side},(_,i)=>taps(i,y0,y1))
  const out=new Map()
  for(let y=0;y<side;y++) for(let x=0;x<side;x++){
    const rgb=[0,0,0]
    for(let j=0;j<5;j++) for(let i=0;i<5;i++){
      const pos=(yy[y][j]*w+xx[x][i])*3
      const wt=(3-Math.abs(i-2))*(3-Math.abs(j-2))
      for(let c=0;c<3;c++) rgb[c]+=raw[pos+c]*wt
    }
    const l=(rgb[0]*.3+rgb[1]*.59+rgb[2]*.11)/81
    const cool=Math.max(0,1-l/105)
    const color=rgb.map((v,c)=>clamp(v/81*1.04+(v/81-l)*.06+cool*[6,-1,11][c]))
    out.set((y+inset)*128+x+inset,color)
  }
  return out
}

const [ink,base,bronze,gold,glint]=['111426','1a3440','906035','e1a553','ffdf92'].map(s=>Buffer.from(s+'ff','hex'))
export function framed(picture) {
  // quantize writes linear RGBA with stride 64; 256 rows hold 128x128.
  const bytes=quantize(picture,42,256)
  for(let y=0;y<128;y++) for(let x=0;x<128;x++){
    const u=Math.min(x,127-x),v=Math.min(y,127-y)
    const edge=Math.min(u,v),corner=u+v
    const offset=(128*y+x)*4
    if(edge<2 || corner<14) {bytes.writeUInt32BE(0,offset);continue}
    let color
    if(edge===2 || corner<16) color=ink
    else if(edge===3 || corner<=17) color=x+y<128?gold:bronze
    else if(edge===4 || corner<=19) color=base
    else if(edge===5 || corner<=21) color=ink
    // Stepped corner inlay with a single reflected point of light.
    if(corner===20 && edge>=5) color=bronze
    if(Math.abs(u-9)+Math.abs(v-9)<=2) color=gold
    if(u===9 && v===9) color=glint
    if(edge===3 && Math.max(u,v)<=24) color=glint
    if(color) bytes.set(color,offset)
  }
  return bytes
}

export function portraits(put) {
  for(const [i,layout] of layouts.entries()){
    const [w,h,,,names]=layout
    const src=fileURLToPath(new URL('./'+(i+1)+'.png',import.meta.url))
    const raw=magick([src,'-alpha','off','-depth','8','rgb:-'])
    if(raw.length!==w*h*3) throw Error('Atlas size mismatch: '+src)
    names.forEach((name,cell)=>put('portrait/'+name+'.png',framed(sampleCell(raw,layout,cell))))
  }
}
