// Amber Twilight. Source order is row-major. The first 29 names have a class_ prefix.
import {fileURLToPath} from 'node:url'
import {magick, sample, quantize} from '../../base_items/pixels.mjs'

const sheets = [
  ['berserker bulwark archer arcane_blade brawler rogue shadowblade marauder skirmisher',415,850,415,830],
  ['archmage alchemist necromancer paladin anorithil wilder wyrmic oozemancer stone_warden',420,810,420,834],
  ['reaver cursed chrono psionic adventurer dwarf_warrior dwarf_caster elf_archer elf_caster',405,830,406,818],
  ['skeleton_caster yeek cornac_female cornac_male dwarf_female dwarf_male ghoul_female ghoul_male halfling_female',394,828,420,833],
  ['halfling_male higher_female higher_male shalore_female shalore_male skeleton_female skeleton_male thalore_female thalore_male',415,835,404,831]
]
const spans = {stone_warden:53,dwarf_warrior:50,dwarf_caster:48,dwarf_female:47,dwarf_male:47,
  halfling_female:43,halfling_male:43,yeek:41,ghoul_male:51,ghoul_female:51}

export function render(src,name) {
  const body = new Map()
  const shift = 55-Math.floor(Math.max(...src.keys())/64)
  for(const [pos,rgb] of src) {
    // Open up midtones and recover saturated cloth planes after filtering.
    const l = rgb[0]*.3+rgb[1]*.58+rgb[2]*.12
    const x=pos%64,y=(pos>>6)+shift
    const face=y<=19 && x>=24 && x<=39 && rgb[0]>rgb[1]*1.13 && rgb[1]>rgb[2] && l>97
    const cool=Math.max(0,1-l/130)
    body.set(pos+64*shift,rgb.map((v,i)=> {
      const light=v*1.06+(v-l)*.12+cool*[-5,3,19][i]+(face?[14,30,32][i]:l>60?5:0)
      return Math.min(255,Math.max(0,Math.round(light)))
    }))
  }
  const bytes=quantize(body,19)
  const ink=[20,17,42], shade=[47,33,47], gold=[255,223,136], bronze=[169,103,48]
  const paint=(p,rgb)=>bytes.set([...rgb,255],p*4)
  // Single pixel contour with a continuous contact shadow behind the boots.
  for(const p of body.keys()) for(const d of [-64,64,-1,1])
    if(!body.has(p+d)) paint(p+d,ink)
  const ellipse=(x,y)=>((x-31.5)/24)**2+((y-54.5)/5.5)**2<=1
  for(let y=48;y<=60;y++) for(let x=6;x<=57;x++) {
    const p=y*64+x
    if(bytes[p*4+3]) continue
    if(ellipse(x,y)){
      const rim=!ellipse(x,y-1)||!ellipse(x,y+1)||!ellipse(x-1,y)||!ellipse(x+1,y)
      paint(p,rim?(y<54?bronze:gold):shade)
    } else if(ellipse(x,y-1)||ellipse(x,y+1)||ellipse(x-1,y)||ellipse(x+1,y)) paint(p,ink)
  }
  // Retain the brow, nose and axe bevel at the Cornac starting scale.
  if(name==="berserker"){
    for(const [x,y] of [[30,11],[31,11],[32,10],[28,11],[31,12],[29,14],[30,14]]) paint(64*y+x,ink)
    for(const [x,y] of [[29,12],[32,12],[10,13],[11,12],[12,11],[13,10],[14,9]]) paint(64*y+x,gold)
  }
  return bytes
}

export function heroes(put) {
  for(const [i,[names,x1,x2,y1,y2]] of sheets.entries()) {
    const file=fileURLToPath(new URL('./'+(i+1)+'.png',import.meta.url))
    const pixels=magick([file,'-bordercolor','none','-border','2','-depth','8','rgba:-'])
    const width=1258
    if(pixels.length!==width*width*4) throw Error('Unexpected source dimensions: '+file)
    const sheet={pixels,width,cols:[0,x1+2,x2+2,width],rows:[0,y1+2,y2+2,width]}
    for(const [j,name] of names.split(' ').entries()) {
      const src=sample(sheet,j,spans[name]??52,{cutoff:.42})
      put('player/'+(9*i+j<29?'class_':'')+name+'.png',render(src,name))
    }
  }
}
