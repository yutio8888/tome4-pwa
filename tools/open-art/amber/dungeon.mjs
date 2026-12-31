// Procedural pixel-art generator for Amber Twilight ("琥珀暮野") dungeon set.
// Exports: dungeon(put) where put(relPath, Buffer.from(rgba)) receives 64x64 8-bit RGBA.

const W = 64
const H = 64

function hash(x, y, seed = 0) {
  let n = (x * 374761393 + y * 668265263 + seed * 1442695041) | 0
  n = (n ^ (n >>> 13)) * 1274126177
  return ((n ^ (n >>> 16)) >>> 0) / 4294967296
}

function clamp(v, lo = 0, hi = 255) {
  return v < lo ? lo : v > hi ? hi : v | 0
}

function hex(s) {
  const n = parseInt(s.slice(1), 16)
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255, 255]
}

function mix(c1, c2, t) {
  return [
    clamp(c1[0] + (c2[0] - c1[0]) * t),
    clamp(c1[1] + (c2[1] - c1[1]) * t),
    clamp(c1[2] + (c2[2] - c1[2]) * t),
    clamp((c1[3] ?? 255) + ((c2[3] ?? 255) - (c1[3] ?? 255)) * t),
  ]
}

function makeCanvas() {
  return new Uint8Array(W * H * 4)
}

function setPx(buf, x, y, c) {
  if (x < 0 || x >= W || y < 0 || y >= H) return
  const i = (y * W + x) * 4
  buf[i] = c[0]
  buf[i + 1] = c[1]
  buf[i + 2] = c[2]
  buf[i + 3] = c[3] ?? 255
}

function blendPx(buf, x, y, c) {
  if (x < 0 || x >= W || y < 0 || y >= H) return
  const a = (c[3] ?? 255) / 255
  if (a <= 0) return
  if (a >= 1) return setPx(buf, x, y, c)
  const i = (y * W + x) * 4
  const da = buf[i + 3] / 255
  const oa = a + da * (1 - a)
  if (oa <= 0) return
  buf[i] = clamp((c[0] * a + buf[i] * da * (1 - a)) / oa)
  buf[i + 1] = clamp((c[1] * a + buf[i + 1] * da * (1 - a)) / oa)
  buf[i + 2] = clamp((c[2] * a + buf[i + 2] * da * (1 - a)) / oa)
  buf[i + 3] = clamp(oa * 255)
}

function fillRect(buf, x0, y0, w, h, c) {
  for (let y = y0; y < y0 + h; y++) {
    for (let x = x0; x < x0 + w; x++) setPx(buf, x, y, c)
  }
}

// Amber Twilight + Cyan-Indigo Chiseled Palette
const PAL = {
  // Wall top (dark, recessed)
  topMortar: hex('#111720'),
  topDeep: hex('#161e29'),
  topMid: hex('#1d2735'),
  topLight: hex('#253244'),
  topRim: hex('#3a4c61'),
  topRimHi: hex('#4f657e'),

  // Wall facade (bright, chiseled, upper-left light)
  wallMortar: hex('#161e29'),
  wallShadow: hex('#232e3d'),
  wallDark: hex('#334152'),
  wallMid: hex('#445569'),
  wallLight: hex('#566a80'),
  wallHi: hex('#6c8299'),

  // Floor (low-value blue-gray slate, calm & restrained)
  floorMortar: hex('#202934'),
  floorDark: hex('#242e3b'),
  floorMid: hex('#293442'),
  floorLight: hex('#2f3b4b'),
  floorHi: hex('#354354'),

  // Moss & lichen (cool teal-sage)
  mossDark: hex('#1f3b38'),
  mossMid: hex('#2c524b'),
  mossLight: hex('#3d6e62'),

  // Amber gold accent (sparse)
  amberDark: hex('#8a581c'),
  amberMid: hex('#c98a32'),
  amberLight: hex('#f0bd63'),

  // Warm umber wood + brass hardware
  woodOutline: hex('#1c110b'),
  woodShadow: hex('#3c2214'),
  woodDark: hex('#52301d'),
  woodMid: hex('#6b4027'),
  woodLight: hex('#855233'),
  ironDark: hex('#1e2630'),
  ironMid: hex('#364352'),
  ironHi: hex('#5c6e82'),
  brassDark: hex('#9e681c'),
  brassMid: hex('#d99a38'),
  brassLight: hex('#ffd980'),
}

// Draw a chiseled stone block with upper-left bevel and cyan-indigo bottom-right shadow
function drawChiseledBlock(buf, x0, y0, w, h, seed, {
  mortar = PAL.wallMortar,
  shadow = PAL.wallShadow,
  dark = PAL.wallDark,
  mid = PAL.wallMid,
  light = PAL.wallLight,
  hi = PAL.wallHi,
  chipped = false,
  amberInlay = false,
} = {}) {
  const x1 = x0 + w - 1
  const y1 = y0 + h - 1
  const tone = hash(x0, y0, seed)
  const base = tone < 0.3 ? dark : tone < 0.78 ? mid : light

  for (let y = y0; y <= y1; y++) {
    for (let x = x0; x <= x1; x++) {
      // Chamfered corners
      const isCorner = (x === x0 || x === x1) && (y === y0 || y === y1)
      if (isCorner) {
        setPx(buf, x, y, mortar)
        continue
      }
      if (x === x0 || x === x1 || y === y0 || y === y1) {
        // Mortar border
        setPx(buf, x, y, mortar)
        continue
      }

      const lx = x - x0
      const ly = y - y0
      let c = base

      // Upper-left light bevel
      if (ly === 1 || lx === 1) {
        c = ly === 1 && lx <= 4 ? hi : light
      } else if (ly === h - 2 || lx === w - 2) {
        // Cyan-indigo chiseled shadow on bottom-right
        c = shadow
      } else if (ly === 2 && lx < w - 3) {
        c = mix(base, light, 0.35)
      } else {
        // Subtle hand-carved facet variation (no noisy speckles)
        const n = hash(Math.floor(x / 3), Math.floor(y / 2), seed + 7)
        if (n < 0.14) c = mix(base, dark, 0.45)
        else if (n > 0.88 && ly < h - 3) c = mix(base, light, 0.3)
      }

      setPx(buf, x, y, c)
    }
  }

  // Optional diagonal chisel chip
  if (chipped && w >= 12 && h >= 10) {
    const cx = x0 + Math.floor(w * 0.55)
    const cy = y0 + 1
    setPx(buf, cx, cy, mortar)
    setPx(buf, cx + 1, cy, shadow)
    setPx(buf, cx, cy + 1, shadow)
    setPx(buf, cx - 1, cy + 1, hi)
  }

  // Optional restrained amber-gold / bronze crest emblem (铜金纹章)
  if (amberInlay && w >= 16 && h >= 12) {
    const mx = x0 + Math.floor(w / 2)
    const my = y0 + Math.floor(h / 2)
    // Recessed cyan-indigo backing diamond/shield
    for (let dy = -3; dy <= 3; dy++) {
      for (let dx = -3; dx <= 3; dx++) {
        if (Math.abs(dx) + Math.abs(dy) <= 4) {
          setPx(buf, mx + dx, my + dy, PAL.wallMortar)
        }
      }
    }
    // Bronze-gold emblem cross & center gem
    setPx(buf, mx, my - 2, PAL.amberLight)
    setPx(buf, mx, my - 1, PAL.amberMid)
    setPx(buf, mx, my + 1, PAL.amberDark)
    setPx(buf, mx, my + 2, PAL.amberDark)
    setPx(buf, mx - 2, my, PAL.amberMid)
    setPx(buf, mx - 1, my, PAL.amberLight)
    setPx(buf, mx + 1, my, PAL.amberMid)
    setPx(buf, mx + 2, my, PAL.amberDark)
    setPx(buf, mx - 1, my - 1, PAL.amberDark)
    setPx(buf, mx + 1, my - 1, PAL.amberDark)
    setPx(buf, mx, my, PAL.brassLight)
  }
}

// Draw dark carved wall top section across [y0..y1] in [x0..x1]
function drawWallTopRegion(buf, x0, y0, x1, y1, seed = 1, lipY = -1, { amberStud = false } = {}) {
  for (let y = y0; y <= y1; y++) {
    for (let x = x0; x <= x1; x++) {
      const n = hash(Math.floor(x / 4), Math.floor(y / 3), seed)
      let c = n < 0.35 ? PAL.topDeep : n < 0.85 ? PAL.topMid : PAL.topLight
      setPx(buf, x, y, c)
    }
  }
  // Subtle staggered large stone slab joints on wall top (low contrast, non-mechanical)
  const topJoint = mix(PAL.topDeep, PAL.topMortar, 0.52)
  const topSheen = mix(PAL.topMid, PAL.topLight, 0.35)
  const rowH = 12
  for (let y = y0; y <= y1; y++) {
    const ry = y - y0
    const row = Math.floor(ry / rowH)
    const isHJoint = ry > 2 && ry % rowH === 0
    for (let x = x0; x <= x1; x++) {
      const shift = (row % 2) * 19 + (row % 3) * 7
      const isVJoint = (x + shift) % 36 === 0 && x > x0 + 1 && x < x1 - 1
      const fade = hash(x, y, seed + 5) < 0.25
      if ((isHJoint || isVJoint) && !fade) {
        setPx(buf, x, y, topJoint)
        if (isHJoint && y + 1 <= y1 && hash(x, y, seed + 9) > 0.45) setPx(buf, x, y + 1, topSheen)
      }
    }
  }
  // Crisp beveled front lip separating dark top from bright facade
  if (lipY >= y0 && lipY <= y1) {
    for (let x = x0; x <= x1; x++) {
      setPx(buf, x, lipY - 1, PAL.topMortar)
      setPx(buf, x, lipY, PAL.topRim)
      if (x % 16 !== 0) setPx(buf, x, lipY, PAL.topRimHi)
      if (lipY + 1 <= y1) setPx(buf, x, lipY + 1, PAL.wallMortar)
    }
  }
  if (amberStud) {
    const mx = Math.floor((x0 + x1) / 2)
    const my = Math.floor((y0 + (lipY >= 0 ? lipY - 2 : y1)) / 2)
    setPx(buf, mx, my, PAL.amberLight)
    setPx(buf, mx - 1, my, PAL.amberMid)
    setPx(buf, mx + 1, my, PAL.amberDark)
    setPx(buf, mx, my - 1, PAL.amberMid)
    setPx(buf, mx, my + 1, PAL.amberDark)
  }
}

// Draw bright chiseled ashlar facade in [y=20..63]
function drawWallFacade(buf, x0, x1, yStart, yEnd, seed, opts = {}) {
  const courses = [
    { y: yStart, h: 15, spans: opts.spans0 || [22, 20, 22] },
    { y: yStart + 15, h: 15, spans: opts.spans1 || [14, 24, 16, 10] },
    { y: yStart + 30, h: yEnd - (yStart + 30) + 1, spans: opts.spans2 || [20, 18, 26] },
  ]
  courses.forEach((course, ci) => {
    let cx = x0
    course.spans.forEach((sw, bi) => {
      const w = Math.min(sw, x1 - cx + 1)
      if (w >= 4) {
        drawChiseledBlock(buf, cx, course.y, w, course.h, seed + ci * 31 + bi * 7, {
          chipped: opts.chipped && ci === 1 && bi === 1,
          amberInlay: opts.amberInlay && ci === 1 && bi === 1,
        })
      }
      cx += w
    })
  })
}

function makeGraniteWall(variant) {
  const buf = makeCanvas()
  // Top cap y=0..19, lip at y=18, facade y=20..63
  drawWallTopRegion(buf, 0, 0, 63, 19, 10 + variant, 18)

  if (variant === 1) {
    drawWallFacade(buf, 0, 63, 20, 63, 101)
  } else if (variant === 2) {
    drawWallFacade(buf, 0, 63, 20, 63, 202, {
      spans0: [18, 26, 20],
      spans1: [24, 18, 22],
      spans2: [14, 24, 16, 10],
      chipped: true,
    })
  } else if (variant === 3) {
    // Weathered breach/crack
    drawWallFacade(buf, 0, 63, 20, 63, 303, { chipped: true })
    const crack = [[34, 22], [33, 25], [35, 28], [34, 32], [32, 35], [33, 39], [31, 43], [32, 47], [30, 51]]
    for (let k = 0; k < crack.length - 1; k++) {
      const [ax, ay] = crack[k]
      const [bx, by] = crack[k + 1]
      const steps = Math.max(Math.abs(bx - ax), Math.abs(by - ay))
      for (let s = 0; s <= steps; s++) {
        const px = Math.round(ax + ((bx - ax) * s) / steps)
        const py = Math.round(ay + ((by - ay) * s) / steps)
        setPx(buf, px, py, PAL.wallMortar)
        setPx(buf, px + 1, py, PAL.wallShadow)
        setPx(buf, px - 1, py, PAL.wallLight)
      }
    }
  } else if (variant === 4) {
    // Sparse amber-gold keystone inlay
    drawWallFacade(buf, 0, 63, 20, 63, 404, {
      spans0: [20, 24, 20],
      spans1: [16, 26, 22],
      spans2: [22, 20, 22],
      amberInlay: true,
    })
  } else if (variant === 5) {
    // Stepped masonry + subtle creeping vine & bronze rivet
    drawWallFacade(buf, 0, 63, 20, 63, 505, {
      spans0: [16, 16, 16, 16],
      spans1: [24, 20, 20],
      spans2: [18, 28, 18],
    })
    // Hanging vine on left mortar
    const vinePts = [[15, 20], [16, 23], [15, 26], [17, 29], [16, 33], [15, 36], [16, 39]]
    for (const [vx, vy] of vinePts) {
      setPx(buf, vx, vy, PAL.mossDark)
      setPx(buf, vx - 1, vy + 1, PAL.mossMid)
      setPx(buf, vx + 1, vy, PAL.mossLight)
    }
    setPx(buf, 44, 38, PAL.amberDark)
    setPx(buf, 44, 37, PAL.amberMid)
  } else if (variant === 6) {
    // Lichen / creeping hanging vines from top cap & mortar
    drawWallFacade(buf, 0, 63, 20, 63, 606, { chipped: true })
    const clusters = [
      [12, 20, 7], [20, 34, 8], [44, 34, 9], [28, 49, 7], [52, 21, 6],
    ]
    for (const [cx, cy, r] of clusters) {
      for (let dy = -2; dy <= r; dy++) {
        for (let dx = -r; dx <= r; dx++) {
          const d = Math.abs(dx) * 0.8 + Math.max(0, dy) * 1.1
          if (d <= r * 0.7 && hash(cx + dx, cy + dy, 99) > 0.25) {
            const c = dy <= 0 ? PAL.mossDark : d < r * 0.35 ? PAL.mossLight : PAL.mossMid
            setPx(buf, cx + dx, cy + dy, c)
          }
        }
      }
    }
    // Hanging vine tendrils
    for (const [vx, yStart, len] of [[13, 21, 18], [46, 20, 22]]) {
      for (let k = 0; k < len; k++) {
        const px = vx + Math.round(Math.sin(k * 0.45) * 1.5)
        const py = yStart + k
        setPx(buf, px, py, k % 3 === 0 ? PAL.mossLight : PAL.mossMid)
        if (k % 5 === 2) setPx(buf, px + 1, py, PAL.mossDark)
      }
    }
    // Tiny amber spore flecks
    setPx(buf, 19, 36, PAL.amberMid)
    setPx(buf, 45, 37, PAL.amberLight)
    setPx(buf, 14, 32, PAL.amberLight)
  }
  return buf
}

function makeWallTop(variant) {
  const buf = makeCanvas()
  drawWallTopRegion(buf, 0, 0, 63, 63, 700 + variant * 13, -1, {
    amberStud: variant === 3,
  })
  if (variant === 2) {
    // Subtle carved hairline fissure
    for (let k = 0; k < 14; k++) {
      const px = 22 + k
      const py = 26 + Math.floor(Math.sin(k * 0.5) * 2)
      setPx(buf, px, py, PAL.topMortar)
      setPx(buf, px, py - 1, PAL.topLight)
    }
  } else if (variant === 4) {
    // Subtle moss tuft on top corner
    for (let dy = 0; dy < 7; dy++) {
      for (let dx = 0; dx < 9; dx++) {
        if (dx + dy < 8 && hash(dx, dy, 41) > 0.35) {
          setPx(buf, 10 + dx, 44 + dy, dx + dy < 4 ? PAL.mossLight : PAL.mossDark)
        }
      }
    }
  }
  return buf
}

// Overhang cap (z=18, display_y=-1): transparent y=0..39, dark wall top y=40..63
function makeWall3Cap() {
  const buf = makeCanvas()
  drawWallTopRegion(buf, 0, 40, 63, 63, 811, -1)
  // Crisp top bevel edge at y=40..42
  for (let x = 0; x < W; x++) {
    setPx(buf, x, 40, PAL.topMortar)
    setPx(buf, x, 41, PAL.topRimHi)
    setPx(buf, x, 42, PAL.topRim)
  }
  return buf
}

// Pillar helper: draws a bounded wall segment with 1px dark outer outline
function makePillar(x0, x1, y0, y1, seed, { topOnly = false } = {}) {
  const buf = makeCanvas()
  if (topOnly) {
    drawWallTopRegion(buf, x0, y0, x1, y1, seed, -1)
    for (let x = x0; x <= x1; x++) {
      setPx(buf, x, y0, PAL.topMortar)
      setPx(buf, x, y0 + 1, PAL.topRimHi)
      setPx(buf, x, y0 + 2, PAL.topRim)
    }
    if (x0 > 0) for (let y = y0; y <= y1; y++) {
      setPx(buf, x0, y, PAL.topMortar)
      setPx(buf, x0 + 1, y, PAL.topRim)
    }
    if (x1 < 63) for (let y = y0; y <= y1; y++) {
      setPx(buf, x1, y, PAL.topMortar)
    }
    return buf
  }

  const splitY = y0 + 22
  drawWallTopRegion(buf, x0, y0, x1, splitY - 1, seed, splitY - 2)
  drawWallFacade(buf, x0, x1, splitY, y1, seed + 50, {
    spans0: [18, 22, 24],
    spans1: [24, 18, 22],
    spans2: [20, 22, 22],
  })
  // Crisp outer borders where transparent
  if (y0 > 0) for (let x = x0; x <= x1; x++) setPx(buf, x, y0, PAL.topMortar)
  if (y1 < 63) for (let x = x0; x <= x1; x++) setPx(buf, x, y1, PAL.wallMortar)
  if (x0 > 0) for (let y = y0; y <= y1; y++) setPx(buf, x0, y, PAL.wallMortar)
  if (x1 < 63) for (let y = y0; y <= y1; y++) setPx(buf, x1, y, PAL.wallMortar)
  return buf
}

// Rim edges overlaid by NicerTiles.lua on walls/doors
function makeWallEdgeN() {
  const buf = makeCanvas()
  for (let x = 0; x < W; x++) {
    setPx(buf, x, 0, PAL.topMortar)
    setPx(buf, x, 1, PAL.topRimHi)
    setPx(buf, x, 2, PAL.topRim)
    setPx(buf, x, 3, [PAL.topLight[0], PAL.topLight[1], PAL.topLight[2], 140])
  }
  return buf
}

function makeWallEdgeW() {
  const buf = makeCanvas()
  for (let y = 0; y < H; y++) {
    setPx(buf, 0, y, PAL.topMortar)
    setPx(buf, 1, y, PAL.topRim)
    setPx(buf, 2, y, [PAL.topLight[0], PAL.topLight[1], PAL.topLight[2], 130])
  }
  return buf
}

function makeWallEdgeE() {
  const buf = makeCanvas()
  for (let y = 0; y < H; y++) {
    setPx(buf, 63, y, PAL.topMortar)
    setPx(buf, 62, y, PAL.wallShadow)
    setPx(buf, 61, y, [PAL.topDeep[0], PAL.topDeep[1], PAL.topDeep[2], 120])
  }
  return buf
}

function makeWallFloorShadow() {
  const buf = makeCanvas()
  // Cyan-indigo chiseled cast shadow on floor directly south of a wall
  const alphas = [155, 140, 120, 102, 85, 68, 52, 38, 26, 16, 8]
  for (let y = 0; y < alphas.length; y++) {
    const a = alphas[y]
    for (let x = 0; x < W; x++) {
      setPx(buf, x, y, [12, 18, 28, a])
    }
  }
  return buf
}

// Horizontal arched wooden door (closed or open)
function makeHorizDoor(open) {
  const buf = makeCanvas()
  const openFloor = open ? makeSlateFloor(1, { mode: 'marble' }) : null
  // Surrounding wall top + stone facade
  drawWallTopRegion(buf, 0, 0, 63, 19, 901, 18)
  drawWallFacade(buf, 0, 63, 20, 63, 902, {
    spans0: [18, 28, 18],
    spans1: [16, 32, 16],
    spans2: [18, 28, 18],
  })

  const cx = 31.5
  const archCy = 30
  const outerR = 14.5
  const innerR = 10.5

  for (let y = 15; y < 64; y++) {
    for (let x = 16; x < 48; x++) {
      const dx = x - cx
      const inArchZone = y < archCy
      const dist = Math.hypot(dx, y - archCy)
      const inOuter = inArchZone ? dist <= outerR : Math.abs(dx) <= outerR
      const inInner = inArchZone ? dist <= innerR : Math.abs(dx) <= innerR

      if (!inOuter) continue

      if (!inInner) {
        // Carved stone arch voussoirs
        if (Math.abs(dist - outerR) < 1.1 || (!inArchZone && Math.abs(Math.abs(dx) - outerR) < 1.1)) {
          setPx(buf, x, y, PAL.wallMortar)
        } else if (Math.abs(dist - innerR) < 1.1 || (!inArchZone && Math.abs(Math.abs(dx) - innerR) < 1.1)) {
          setPx(buf, x, y, PAL.wallMortar)
        } else {
          // Voussoir joint lines
          const angle = Math.atan2(y - archCy, dx)
          const isJoint = inArchZone
            ? Math.abs(((angle + Math.PI) * 5) % 1) < 0.09
            : (y - archCy) % 10 === 0
          if (isJoint) {
            setPx(buf, x, y, PAL.wallMortar)
          } else {
            const isHi = dx < 0 || (inArchZone && y < archCy - 6)
            setPx(buf, x, y, isHi ? PAL.wallHi : PAL.wallMid)
          }
        }
        continue
      }

      // Inside arch opening
      if (open) {
        // Opaque walkable dark slate floor inside archway + inner doorframe cast shadow
        const fi = (y * W + x) * 4
        let fc = [openFloor[fi], openFloor[fi + 1], openFloor[fi + 2], 255]
        const shadowBand = (inArchZone && dist >= innerR - 3.2) || (x <= 28 && y >= 22)
        if (shadowBand) {
          fc = mix(fc, PAL.topMortar, inArchZone && dist >= innerR - 1.6 ? 0.65 : 0.35)
        } else if (y <= 25) {
          fc = mix(fc, PAL.topMortar, 0.28)
        }
        setPx(buf, x, y, fc)

        // Swung-open door leaf tucked against left jamb with brass edge latch
        if (x >= 21 && x <= 26 && y >= 21 && y <= 61) {
          if (x === 21 || x === 26 || y === 21 || y === 61) {
            setPx(buf, x, y, PAL.woodOutline)
          } else if (y === 31 || y === 32 || y === 49 || y === 50) {
            setPx(buf, x, y, x < 24 ? PAL.ironMid : PAL.ironDark)
            if (x === 23) setPx(buf, x, y, PAL.brassMid)
          } else if (y === 41 && x >= 24) {
            setPx(buf, x, y, x === 25 ? PAL.brassLight : PAL.brassMid)
          } else {
            setPx(buf, x, y, x < 24 ? PAL.woodLight : PAL.woodDark)
          }
        }
      } else {
        // Closed warm umber wooden planks
        const plank = Math.floor((x - 21) / 5)
        const isSeam = (x - 21) % 5 === 0
        if (isSeam) {
          setPx(buf, x, y, PAL.woodOutline)
        } else if (y === 31 || y === 32 || y === 49 || y === 50) {
          // Forged iron strap + warm brass rivets for 32px readability
          const isRivet = (x - 23) % 5 === 0
          setPx(buf, x, y, isRivet ? (y % 2 === 1 ? PAL.brassLight : PAL.brassDark) : (y % 2 === 1 ? PAL.ironMid : PAL.ironDark))
        } else {
          let c = plank % 2 === 0 ? PAL.woodMid : PAL.woodDark
          if ((x - 21) % 5 === 1 && y < 56) c = PAL.woodLight
          if (inArchZone && dist > innerR - 2.2) c = PAL.woodShadow
          setPx(buf, x, y, c)
        }
      }
    }
  }

  if (!open) {
    // High-contrast warm brass ring + dark escutcheon backing for 32px readability
    const rx = 38, ry = 41
    for (let dy = -3; dy <= 3; dy++) {
      for (let dx = -3; dx <= 3; dx++) {
        if (Math.abs(dx) <= 2 && Math.abs(dy) <= 2) {
          setPx(buf, rx + dx, ry + dy, PAL.woodOutline)
        }
      }
    }
    for (let dy = -2; dy <= 2; dy++) {
      for (let dx = -2; dx <= 2; dx++) {
        const d = Math.abs(dx) + Math.abs(dy)
        if (d === 2 || d === 3) {
          setPx(buf, rx + dx, ry + dy, dy < 0 ? PAL.brassLight : PAL.brassMid)
        } else if (d === 1) {
          setPx(buf, rx + dx, ry + dy, PAL.brassDark)
        } else if (d === 0) {
          setPx(buf, rx + dx, ry + dy, PAL.woodOutline)
        }
      }
    }
  }

  return buf
}

// Vertical door (closed or open) + north cap
function makeVertDoor(open) {
  const buf = makeCanvas()
  // Top jamb (x=21..42, y=0..11) and bottom jamb (x=21..42, y=52..63)
  drawWallTopRegion(buf, 21, 0, 42, 11, 930, -1)
  drawWallTopRegion(buf, 21, 52, 42, 63, 931, -1)
  for (let x = 21; x <= 42; x++) {
    setPx(buf, x, 0, PAL.topMortar)
    setPx(buf, x, 11, PAL.topMortar)
    setPx(buf, x, 52, PAL.topMortar)
    setPx(buf, x, 63, PAL.topMortar)
    setPx(buf, x, 53, PAL.topRimHi)
  }
  for (let y = 0; y <= 11; y++) {
    setPx(buf, 21, y, PAL.topMortar)
    setPx(buf, 42, y, PAL.topMortar)
  }
  for (let y = 52; y <= 63; y++) {
    setPx(buf, 21, y, PAL.topMortar)
    setPx(buf, 42, y, PAL.topMortar)
  }

  if (!open) {
    // Closed vertical door leaf (x=26..37, y=12..51)
    for (let y = 12; y <= 51; y++) {
      for (let x = 26; x <= 37; x++) {
        if (x === 26 || x === 37 || x === 31) {
          setPx(buf, x, y, PAL.woodOutline)
        } else if (y === 23 || y === 24 || y === 40 || y === 41) {
          setPx(buf, x, y, y % 2 === 1 ? PAL.ironMid : PAL.ironDark)
        } else {
          setPx(buf, x, y, x < 31 ? PAL.woodLight : PAL.woodMid)
        }
      }
    }
    // High-contrast brass handle/ring on both faces of vertical door
    for (const [bx, by] of [[28, 31], [34, 31]]) {
      setPx(buf, bx, by, PAL.woodOutline)
      setPx(buf, bx, by - 1, PAL.brassLight)
      setPx(buf, bx + 1, by, PAL.brassMid)
      setPx(buf, bx, by + 1, PAL.brassDark)
    }
    setPx(buf, 29, 23, PAL.brassMid)
    setPx(buf, 29, 40, PAL.brassMid)
  } else {
    // Open vertical door leaf swung east at top (x=36..58, y=12..21)
    // Middle passage y=22..51 remains 100% transparent (except 1px shadow at y=22)!
    for (let y = 12; y <= 21; y++) {
      for (let x = 36; x <= 58; x++) {
        if (y === 12 || y === 21 || x === 36 || x === 58) {
          setPx(buf, x, y, PAL.woodOutline)
        } else if (x === 43 || x === 51) {
          setPx(buf, x, y, y < 16 ? PAL.ironMid : PAL.ironDark)
          if (y === 15) setPx(buf, x, y, PAL.brassMid)
        } else {
          setPx(buf, x, y, y < 16 ? PAL.woodLight : PAL.woodDark)
        }
      }
    }
    for (let x = 37; x <= 57; x++) {
      setPx(buf, x, 22, [12, 18, 28, 110])
    }
    // Bright brass latch at tip of open leaf
    setPx(buf, 54, 18, PAL.brassLight)
    setPx(buf, 55, 18, PAL.brassMid)
    setPx(buf, 54, 19, PAL.brassDark)
  }
  return buf
}

function makeVertDoorNorth() {
  const buf = makeCanvas()
  drawWallTopRegion(buf, 21, 48, 42, 63, 940, -1)
  for (let x = 21; x <= 42; x++) {
    setPx(buf, x, 48, PAL.topMortar)
    setPx(buf, x, 49, PAL.topRimHi)
  }
  for (let y = 48; y <= 63; y++) {
    setPx(buf, 21, y, PAL.topMortar)
    setPx(buf, 42, y, PAL.topMortar)
  }
  return buf
}

// Calm, restrained blue-gray slate flagstones: unequal widths, low-contrast weathered seams, subtle corner chips
function makeSlateFloor(variant, { mode = 'marble' } = {}) {
  const buf = makeCanvas()
  const baseDark = mode === 'maze' ? hex('#1c2430') : PAL.floorDark
  const baseMid = mode === 'maze' ? hex('#222c3b') : PAL.floorMid
  const baseLight = mode === 'maze' ? hex('#273344') : PAL.floorLight
  const baseHi = mode === 'maze' ? hex('#2d3b4e') : PAL.floorHi
  const mortar = mode === 'maze' ? hex('#18202b') : mix(PAL.floorDark, PAL.floorMortar, 0.65)

  // Unequal row heights summing to 64 (wraps seamlessly at 0/64): 20, 24, 20
  const rowBounds = [0, 20, 44, 64]
  // Unequal slab widths per row summing to 64 (shared 0/64 wrap)
  const rowCols = [
    [0, 26, 46, 64],
    [0, 18, 42, 64],
    [0, 30, 50, 64],
  ]

  for (let y = 0; y < H; y++) {
    const r = y < rowBounds[1] ? 0 : y < rowBounds[2] ? 1 : 2
    const ry0 = rowBounds[r]
    const ry1 = rowBounds[r + 1] - 1
    const cols = rowCols[r]

    for (let x = 0; x < W; x++) {
      const cIdx = x < cols[1] ? 0 : x < cols[2] ? 1 : 2
      const cx0 = cols[cIdx]
      const cx1 = cols[cIdx + 1] - 1

      const tone = hash(cIdx + r * 3, r, 55 + (mode === 'maze' ? 9 : 0))
      let c = tone < 0.38 ? baseMid : tone < 0.80 ? baseLight : baseDark

      const onLeft = x === cx0
      const onTop = y === ry0
      const onRight = x === cx1
      const onBottom = y === ry1
      // Chamfered corner chip (2px diagonal cut at slab intersections)
      const nearCorner = (Math.abs(x - cx0) + Math.abs(y - ry0) <= 1) || (Math.abs(x - cx1) + Math.abs(y - ry0) <= 1)
      const skipSeam = hash(x, y, 37) < 0.30

      if ((onLeft || onTop || nearCorner) && !skipSeam) {
        c = mortar
      } else if ((x === cx0 + 1 || y === ry0 + 1) && !skipSeam) {
        c = mix(c, baseHi, 0.28)
      } else if (onRight || onBottom) {
        c = mix(c, mortar, 0.22)
      } else {
        const n = hash(Math.floor(x / 7), Math.floor(y / 6), 120 + variant * 17)
        if (n < 0.12) c = mix(c, baseDark, 0.28)
        else if (n > 0.90) c = mix(c, baseHi, 0.22)
      }
      setPx(buf, x, y, c)
    }
  }

  // Restrained per-variant details (keep center clean for actor readability)
  if (variant === 2) {
    // Subtle hairline fracture
    for (let k = 0; k < 11; k++) {
      setPx(buf, 34 + k, 11 + (k >> 2), mortar)
    }
  } else if (variant === 3) {
    // Subtle corner chip + tiny cool moss fleck
    setPx(buf, 18, 20, mortar)
    setPx(buf, 19, 21, PAL.mossMid)
    setPx(buf, 20, 21, PAL.mossDark)
  } else if (variant === 4) {
    // Hairline crack + 2px warm amber dust fleck
    for (let k = 0; k < 8; k++) {
      setPx(buf, 44 + k, 36 + (k >> 1), mortar)
    }
    setPx(buf, 14, 10, PAL.amberDark)
    setPx(buf, 15, 10, PAL.amberMid)
  }

  if (mode === 'oldstone') {
    for (let k = 0; k < 9; k++) {
      setPx(buf, 8 + k, 50 + ((k * 2) % 3), mortar)
    }
    setPx(buf, 49, 44, PAL.mossMid)
    setPx(buf, 50, 44, PAL.mossLight)
    setPx(buf, 50, 45, PAL.mossDark)
  } else if (mode === 'maze') {
    for (let x = 8; x < 56; x += 2) {
      if (hash(x, 6, 3) > 0.3) setPx(buf, x, 6, mortar)
    }
  }

  return buf
}

export function dungeon(put) {
  // 19 granite_wall*.png files
  put('granite_wall1.png', Buffer.from(makeGraniteWall(1)))
  put('granite_wall2.png', Buffer.from(makeGraniteWall(2)))
  put('granite_wall_v3.png', Buffer.from(makeGraniteWall(3)))
  put('granite_wall_v4.png', Buffer.from(makeGraniteWall(4)))
  put('granite_wall_v5.png', Buffer.from(makeGraniteWall(5)))
  put('granite_wall_lichen.png', Buffer.from(makeGraniteWall(6)))

  put('granite_wall3.png', Buffer.from(makeWall3Cap()))
  put('granite_wall_top_01.png', Buffer.from(makeWallTop(1)))
  put('granite_wall_top_02.png', Buffer.from(makeWallTop(2)))
  put('granite_wall_top_03.png', Buffer.from(makeWallTop(3)))
  put('granite_wall_top_04.png', Buffer.from(makeWallTop(4)))

  put('granite_wall_pillar_1.png', Buffer.from(makePillar(12, 63, 0, 63, 801)))
  put('granite_wall_pillar_2.png', Buffer.from(makePillar(0, 63, 0, 60, 802)))
  put('granite_wall_pillar_3.png', Buffer.from(makePillar(0, 51, 0, 63, 803)))
  put('granite_wall_pillar_7.png', Buffer.from(makePillar(12, 63, 40, 63, 807, { topOnly: true })))
  put('granite_wall_pillar_8.png', Buffer.from(makeWall3Cap()))
  put('granite_wall_pillar_9.png', Buffer.from(makePillar(0, 51, 40, 63, 809, { topOnly: true })))
  put('granite_wall_pillar_small.png', Buffer.from(makePillar(12, 51, 0, 63, 810)))
  put('granite_wall_pillar_small_top.png', Buffer.from(makePillar(12, 51, 40, 63, 811, { topOnly: true })))

  // 6 granite_door*.png files
  put('granite_door1.png', Buffer.from(makeHorizDoor(false)))
  put('granite_door1_open.png', Buffer.from(makeHorizDoor(true)))
  put('granite_door1_vert.png', Buffer.from(makeVertDoor(false)))
  put('granite_door1_vert_north.png', Buffer.from(makeVertDoorNorth()))
  put('granite_door1_open_vert.png', Buffer.from(makeVertDoor(true)))
  put('granite_door1_open_vert_north.png', Buffer.from(makeVertDoorNorth()))

  // 3 wall_edge_*.png + 1 wall_floor_shadow.png
  put('wall_edge_n.png', Buffer.from(makeWallEdgeN()))
  put('wall_edge_w.png', Buffer.from(makeWallEdgeW()))
  put('wall_edge_e.png', Buffer.from(makeWallEdgeE()))
  put('wall_floor_shadow.png', Buffer.from(makeWallFloorShadow()))

  // 7 floor files
  put('marble_floor.png', Buffer.from(makeSlateFloor(1, { mode: 'marble' })))
  put('marble_floor_v2.png', Buffer.from(makeSlateFloor(2, { mode: 'marble' })))
  put('marble_floor_v3.png', Buffer.from(makeSlateFloor(3, { mode: 'marble' })))
  put('marble_floor_v4.png', Buffer.from(makeSlateFloor(4, { mode: 'marble' })))
  put('floor_tile.png', Buffer.from(makeSlateFloor(1, { mode: 'floor' })))
  put('oldstone_floor.png', Buffer.from(makeSlateFloor(2, { mode: 'oldstone' })))
  put('maze_floor.png', Buffer.from(makeSlateFloor(1, { mode: 'maze' })))
}
