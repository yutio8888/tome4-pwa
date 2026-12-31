// Amber Twilight. New appearances only. Each suffix describes the NEW cell.
import {fileURLToPath} from 'node:url'
import {magick, sample} from '../../base_items/pixels.mjs'
import {render} from '../heroes/index.mjs'

const sheets = [
  ['berserker_female bulwark_female archer_male arcane_blade_male brawler_female rogue_male shadowblade_female marauder_male skirmisher_female',411,844,410,828],
  ['archmage_female alchemist_male necromancer_female paladin_female anorithil_male wilder_male wyrmic_female oozemancer_female stone_warden_female',415,831,414,834],
  ['reaver_female cursed_female chrono_male psionic_female adventurer_female dwarf_warrior_female dwarf_caster_female elf_archer_male elf_caster_female',416,828,406,829]
]
const spans = {stone_warden_female:52,dwarf_warrior_female:50,dwarf_caster_female:48}

export function companions(put) {
  for(const [i,[names,x1,x2,y1,y2]] of sheets.entries()) {
    const file=fileURLToPath(new URL('./'+(i+1)+'.png',import.meta.url))
    const pixels=magick([file,'-depth','8','rgba:-'])
    const width=1254
    if(pixels.length!==width*width*4) throw Error('Unexpected source dimensions: '+file)
    const sheet={pixels,width,cols:[0,x1,x2,width],rows:[0,y1,y2,width]}
    for(const [j,key] of names.split(' ').entries()) {
      const src=sample(sheet,j,spans[key]??52,{cutoff:.42})
      put('player/amber/class_'+key+'.png',render(src,key))
    }
  }
}
