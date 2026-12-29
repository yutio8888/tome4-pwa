// Offline atlas compiler. The game reads the finished 64 px PNGs, never this JS or the raw sheets.
// Run with Node + ImageMagick 7. All geometry and material detail come from the RGBA sources.
import {magick, sample, quantize} from './pixels.mjs'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {join} from 'node:path'
import {fileURLToPath} from 'node:url'

const root = fileURLToPath(new URL('.', import.meta.url))
const output = process.argv[2] || join(root, 'compiled')
const {families, gauntlets} = JSON.parse(readFileSync(join(root, 'atlas.json'), 'utf8'))
function readSheet(id) {
  const name = join(root, 'raw', id + '.png')
  const [width,height] = magick(['identify','-format','%w %h',name]).toString().split(' ').map(Number)
  const rows = id === 'gauntlets' ? [0,627,1254] : [0,500,id===3 ? 994 : 975,1536]
  if (height !== rows.at(-1) || width !== (rows.length === 3 ? 1254 : 1024)) throw Error(name)
  return {width,rows,pixels:magick([name,'-depth','8','rgba:-'])}
}

// Bring shadowed leather and metal up to inventory contrast, preserving the key light.
function prepare(sprite,cell,tier) {
  const lifts = [
    [.77,.81,.64,.73,.67], [.80,.95,.83,.91,.91],
    [.81,.81,.61,.70,.70], [.76,.93,.79,.92,.86]
  ]
  for (const [pos,rgb] of sprite) {
    const edge = [-1,1,-64,64].some(d=>!sprite.has(pos+d))
    const Y = .21*rgb[0]+.72*rgb[1]+.07*rgb[2]
    // Raise midtones without lifting the deepest outline inks.
    const lift = lifts[cell][tier]
    let y = 10 + 245 * (Math.max(0,Y-12) / 243)**lift
    if (edge) y*=.66
    const gain = Math.min(1.65, (y+26)/(Y+26))
    const c=rgb.map(v=>y+gain*(v-Y))
    if ((cell===1 || cell===3) && tier<2 && Math.abs(c[0]-c[2])<(tier?32:46)) {
      c[0]=y-7; c[1]=y; c[2]=y+12
    }
    if (cell===2 && tier===4 && c[1]>c[0] && c[1]>c[2]) {
      c[0]*=.83; c[2]+=.20*(c[1]-c[2])
    }
    sprite.set(pos,c.map(v=>Math.round(Math.max(0,Math.min(255,v)))))
  }
}

mkdirSync(output,{recursive:true})
const fixes=readSheet('gauntlets')
for(let t=0;t<5;t++) {
  const sheet=readSheet(t+1)
  families.forEach(({kind,materials,span},cell)=>{
    const key=kind+'_'+materials[t]
    const patch=gauntlets[key]
    const sprite=sample(patch===undefined?sheet:fixes, patch??cell, span)
    prepare(sprite,cell,t)
    const buf=quantize(sprite,11)
    const png=magick(['-size','64x64','-depth','8','rgba:-','-strip','png32:-'],buf)
    writeFileSync(join(output,key+'.png'),png)
  })
}
