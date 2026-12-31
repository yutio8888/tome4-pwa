// Four additional player ancestries use matching small figures and busts.
// The ninth study is the armored female ogre shield-bearer.
import {fileURLToPath} from 'node:url'
import {magick, sample} from '../base_items/pixels.mjs'
import {Ink, sheet} from './ink.mjs'
import {render} from './heroes/index.mjs'
import {sampleCell, framed} from './portraits/index.mjs'

export function kindreds(put) {
  const path=fileURLToPath(new URL('./sheets/16-kindreds/raw.png',import.meta.url))
  const raw=magick([path,'-alpha','off','-depth','8','rgb:-'])
  if(raw.length!==1254*1254*3) throw Error('Expected a 1254 x 1254 portrait sheet')
  const figures=sheet('17-company')
  for(const [n,name] of ['ogre_female','ogre_male','yeek_female','yeek_male',
      'lich_female','lich_male','runic_golem_female','runic_golem_male','ogre_guard_female'].entries()) {
    const portrait=framed(sampleCell(raw,[1254,1254,3,3],n))
    const figure=render(sample(figures[n],0,n===2||n===3?42:53,{cutoff:.42}),name)
    put('portrait/amber/'+name+'.png',new Ink(128,128,portrait))
    put('player/amber/'+name+'.png',figure)
  }
}
