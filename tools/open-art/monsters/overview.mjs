// Assemble the published NPCs at native scale, preserving the source sheet order.
import {mkdtempSync, readFileSync, rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {fileURLToPath} from 'node:url'
import {magick} from '../base_items/pixels.mjs'

const root = fileURLToPath(new URL('.', import.meta.url))
const pack = join(root, '../../../game/modules/tome/data/gfx/open_art/npc')
const target = join(root, '../qa/qa_npc_overview.png')
const read = path => JSON.parse(readFileSync(join(root, path), 'utf8'))
const roster = read('roster.json')
const titles = read('titles.json')
const keys = new Set()
const groups = read('batches.json').map(id => {
  if (!/^\d+_[a-z0-9_]+$/.test(id) || !titles[id]) throw Error('Invalid batch ' + id)
  const rows = read(id + '/atlas.json').cells.filter(Boolean).map(({key}) => {
    if (!/^[a-z0-9_-]+$/.test(key) || keys.has(key)) throw Error('Invalid key ' + key)
    keys.add(key)
    return {file: join(pack, key + '.png'), height: roster[key].height}
  })
  return {id, rows}
})
const tall = [...keys].filter(key => roster[key].height === 128).length
const width = 2624, gap = 14
const bg = '#0e161b', slate = '#1b2b32', gold = '#f1c486', jade = '#96dbc2'
const font = 'Noto-Sans-CJK-SC'
const tmp = mkdtempSync(join(tmpdir(), 'te4-npc-index-'))

function strip(items, start) {
  const maxHeight = Math.max(...items.flatMap(g => g.rows.map(row => row.height)))
  const height = maxHeight + 60
  const out = join(tmp, start + '.png')
  const args = ['-size', width + 'x' + height, 'xc:' + bg, '-font', font]
  const text = (x, y, size, color, value) => args.push(
    '-pointsize', '' + size, '-fill', color, '-annotate', '+' + x + '+' + y, value)
  let x = gap
  if (start === 0) {
    text(31, 34, 17, gold, 'T O M E     /     O P E N   A R T                                         B E S T I A R Y')
    text(28, 85, 44, '#e5eee9', '怪物与 NPC 图鉴')
    text(31, 116, 19, jade, keys.size + ' 张专图     /     ' + (keys.size - tall) +
      ' 张单格     /     ' + tall + ' 张双格     /     ' + groups.length + ' 批')
    text(642, 81, 25, '#d0dedd', '64 × 64     +     64 × 128')
    text(642, 115, 18, '#9eb6bb', '原尺寸图版      ·      按图集顺序排列      ·      CC0-1.0')
    x = Math.round(width * .6)
  }
  const count = items.reduce((n, g) => n + g.rows.length, 0)
  const pitch = (width - x - items.length * (gap + 24)) / count
  if (pitch < 64) throw Error('More space needed on row ' + start)
  for (const {id, rows} of items) {
    const w = Math.round(rows.length * pitch) + 24
    args.push('-fill', slate, '-draw', 'roundrectangle ' + x + ',0 ' +
      (x + w) + ',' + (height - gap) + ' 9,9')
    text(x + 14, 26, 17, gold, id.split('_')[0])
    text(x + 54, 26, 18, jade, titles[id])
    text(x + 74 + 18 * titles[id].length, 26, 14, '#92aeb5',
      id.slice(3).replaceAll('_', ' ').toUpperCase())
    text(x + w - 47, 26, 15, '#b9cbcf', '× ' + rows.length)
    rows.forEach(({file, height: h}, i) => {
      const left = x + 12 + Math.round(pitch * (i + .5)) - 32
      const top = height - gap - 7 - h
      args.push(file, '-geometry', '+' + left + '+' + top, '-compose', 'Over', '-composite')
    })
    x += w + gap
  }
  magick([...args, '-depth', '8', '-strip', out])
  return out
}

try {
  // Keep a bounded working set by composing one horizontal strip at a time.
  const rows = [strip(groups.slice(0, 1), 0)]
  for (let i = 1; i < groups.length; i += 3) rows.push(strip(groups.slice(i, i + 3), i))
  const check = process.argv.includes('--check')
  const output = check ? join(tmp, 'check.png') : target
  magick(['-size', width + 'x' + gap, 'xc:' + bg, ...rows, '-append', '-depth', '8', '-strip', output])
  if (check) {
    const digest = path => magick([path, '-format', '%#', 'info:']).toString()
    if (digest(output) !== digest(target)) throw Error('Stale NPC overview')
  }
  console.log((check ? 'Checked' : 'Wrote') + ' overview of ' + keys.size + ' sprites in ' + groups.length + ' batches.')
} finally {
  rmSync(tmp, {recursive: true, force: true})
}
