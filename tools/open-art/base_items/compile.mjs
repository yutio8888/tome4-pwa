// Offline conversion of transparent ImageGen contact sheets to 64x64 game PNGs.
// Usage: node tools/open-art/base_items/compile.mjs [--artifacts] <batch> [output directory]
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {join} from 'node:path'
import {fileURLToPath} from 'node:url'
import {magick, quantize, sample} from './pixels.mjs'

const args = process.argv.slice(2)
const artifacts = args[0] === '--artifacts'
if (artifacts) args.shift()
const root = fileURLToPath(new URL(artifacts ? '../fixed_artifacts/' : '.', import.meta.url))
const [batch, target] = args
if (!/^[a-z][a-z0-9_]+$/.test(batch || '') || args.length > 2) throw Error('Specify one atlas batch')
const dir = join(root, batch)
const output = target || join(root, 'compiled', batch)
const atlas = JSON.parse(readFileSync(join(dir, 'atlas.json'), 'utf8'))

// Sheets have slightly irregular spacing. Find clear gutters nearest the intended
// divisions without cutting through an opaque pixel of a sprite.
function divisions(hist, count) {
  const pitch = hist.length / count
  const result = [0]
  for (let i=1; i<count; i++) {
    const center = Math.round(i * pitch)
    let cut = null
    for (let d=0; d<pitch/4 && !cut; d++) {
      for (const n of [center-d, center+d]) {
        if (!hist[n-1] && !hist[n] && !hist[n+1]) { cut = n; break }
      }
    }
    if (!cut) throw Error('No clear gutter at '+center+'px, verify the source sheet')
    result.push(cut)
  }
  return [...result,hist.length]
}

function readSheet({name, grid=[2,3], rows, cols, alphaFloor=0}) {
  const src = join(dir,'raw',name+'.png')
  const [width,height] = magick(['identify','-format','%w %h',src]).toString().split(' ').map(Number)
  const pixels = magick([src,'-depth','8','rgba:-'])
  // Some raw sheets contain a semi-transparent matte in the gutters.
  // Discard it before both measuring and sampling the foreground.
  if (!Number.isInteger(alphaFloor) || alphaFloor<0 || alphaFloor>255) throw Error('Invalid alpha floor')
  const xs = new Uint32Array(width), ys = new Uint32Array(height)
  for (let y=0; y<height; y++) for (let x=0; x<width; x++) {
    const a = (y*width+x)*4+3
    if (pixels[a] < alphaFloor) pixels[a] = 0
    if (pixels[a] >= 128) { xs[x]++; ys[y]++ }
  }
  return {width,pixels,cols:cols||divisions(xs,grid[0]),rows:rows||divisions(ys,grid[1])}
}

// Remove detached specks from the cutout. Never silently lose a substantial part.
function prune(sprite, key, keepParts) {
  if (keepParts !== undefined && (!Number.isInteger(keepParts) || keepParts < 1 || keepParts > 9))
    throw Error('Invalid minimum component size: '+key)
  const remaining = new Set(sprite.keys())
  const groups = []
  for (const pos of remaining) {
    const component = [pos]
    remaining.delete(pos)
    for (const p of component) {
      for (const d of [-65,-64,-63,-1,1,63,64,65]) {
        if (remaining.delete(p+d)) component.push(p+d)
      }
    }
    groups.push(component)
  }
  groups.sort((a,b)=>b.length-a.length)
  if (!groups.length || groups[0].length < 64) throw Error('Empty sprite: '+key)
  for (const dot of groups.slice(1)) {
    // Some artifacts have floating shards, arcs or vibration marks.
    if (keepParts !== undefined && dot.length >= keepParts) continue
    if (dot.length > 8) throw Error(key+' has a detached component of '+dot.length+' px')
    for (const pos of dot) sprite.delete(pos)
  }
}

function grade(sprite, {lift=.87, chroma=1.06, edge=.72}) {
  for (const [p,rgb] of sprite) {
    const boundary = [-64,-1,1,64].some(d=>!sprite.has(p+d))
    const y = .21*rgb[0]+.72*rgb[1]+.07*rgb[2]
    const target = (8+247*(Math.max(0,y-10)/245)**lift)*(boundary ? edge : 1)
    const gain = chroma*Math.min(1.45,(target+26)/(y+26))
    sprite.set(p,rgb.map(v=>Math.round(Math.max(0,Math.min(255,target+gain*(v-y))))))
  }
}

// Stabilize straight bevels only where the source is a single material.
// Reuse the median sample along each x+y diagonal. Never fill a gap, change
// the cutout, or mix neighboring rails across an inlay or a blade edge.
function straighten(sprite, rails) {
  for (const [left,right,from,to] of rails) {
    if (![left,right,from,to].every(Number.isInteger) || left<3 || right>60 ||
        left>=right || from>to || from-right<3 || to-left>60)
      throw Error('Invalid diagonal sampling range')
    for (let sum=from; sum<=to; sum++) {
      const line = []
      for (let x=left; x<=right; x++) {
        const pos = (sum-x)*64+x
        if (!sprite.has(pos)) throw Error('Gap in bevel at x='+x+' sum='+sum)
        line.push(pos)
      }
      const brightness = ([r,g,b])=>r+2*g+b
      const colors = line.map(p=>sprite.get(p)).sort((a,b)=>brightness(a)-brightness(b))
      for (const pos of line) sprite.set(pos,colors[Math.floor(colors.length/2)])
    }
  }
}

mkdirSync(output,{recursive:true})
const seen = new Set()
for (const sheet of atlas.sheets) {
  const source = readSheet(sheet)
  const count = (source.cols.length-1)*(source.rows.length-1)
  if (sheet.cells.length !== count) throw Error(sheet.name+' needs '+count+' cell entries')
  for (const [index,entry] of sheet.cells.entries()) {
    if (entry === null) continue
    const {key,span,...options} = {...sheet.defaults,...entry}
    if (!/^[a-z0-9_-]+$/.test(key) || seen.has(key)) throw Error('Invalid or duplicate sprite: '+key)
    if (!Number.isInteger(span) || span<16 || span>58) throw Error('Invalid span for '+key)
    seen.add(key)
    let sprite = sample(source,index,span,options)
    // The arrow particle system rotates a lower-left-facing sprite.
    if (options.rotate180) sprite = new Map([...sprite].map(([pos,rgb])=>[4095-pos,rgb]))
    prune(sprite,key,options.keepParts)
    // Keep the feet of a chest fixed when its lid opens or disappears.
    if (options.bottom !== undefined) {
      const y = Math.floor(Math.max(...sprite.keys()) / 64) + 1
      const shift = (options.bottom - y) * 64
      if (!Number.isInteger(options.bottom) || options.bottom > 61 || Math.min(...sprite.keys()) + shift < 3 * 64)
        throw Error('Invalid bottom anchor for ' + key)
      sprite = new Map([...sprite].map(([pos,rgb])=>[pos + shift,rgb]))
    }
    grade(sprite,options)
    if (options.rails) straighten(sprite,options.rails)
    const bytes = quantize(sprite,options.colors ?? 14)
    const png = magick(['-size','64x64','-depth','8','rgba:-','-strip','png32:-'],bytes)
    writeFileSync(join(output,key+'.png'),png)
  }
}
console.log(batch,seen.size,'sprites compiled to',output)
