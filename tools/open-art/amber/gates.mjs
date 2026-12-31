// Procedural pixel-art generator for Amber Twilight ("琥珀暮野") portals, stairs, ladders, arrows & sealed doors.
// Exports: gates(put) where put(relPath, Buffer.from(rgba)) receives 64x64 8-bit RGBA.

const W = 64
const H = 64

function clamp(v, lo = 0, hi = 255) {
  return v < lo ? lo : v > hi ? hi : v | 0
}

function hex(s) {
  const n = parseInt(s.slice(1), 16)
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255, 255]
}

function rgba(r, g, b, a = 255) {
  return [clamp(r), clamp(g), clamp(b), clamp(a)]
}

function mix(c1, c2, t) {
  return [
    clamp(c1[0] + (c2[0] - c1[0]) * t),
    clamp(c1[1] + (c2[1] - c1[1]) * t),
    clamp(c1[2] + (c2[2] - c1[2]) * t),
    clamp((c1[3] ?? 255) + ((c2[3] ?? 255) - (c1[3] ?? 255)) * t),
  ]
}

function hash(x, y, seed = 0) {
  let n = (x * 374761393 + y * 668265263 + seed * 1442695041) | 0
  n = (n ^ (n >>> 13)) * 1274126177
  return ((n ^ (n >>> 16)) >>> 0) / 4294967296
}

function makeCanvas() {
  return new Uint8Array(W * H * 4)
}

function getPx(buf, x, y) {
  if (x < 0 || x >= W || y < 0 || y >= H) return [0, 0, 0, 0]
  const i = (y * W + x) * 4
  return [buf[i], buf[i + 1], buf[i + 2], buf[i + 3]]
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

// Add 1px deep indigo outline around opaque/semi-opaque pixel art
function addOutline(buf, outlineColor, threshold = 160) {
  const copy = new Uint8Array(buf)
  const dirs = [[-1, 0], [1, 0], [0, -1], [0, 1]]
  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      const i = (y * W + x) * 4
      if (copy[i + 3] >= threshold) continue
      let touch = false
      for (const [dx, dy] of dirs) {
        const nx = x + dx, ny = y + dy
        if (nx >= 0 && nx < W && ny >= 0 && ny < H) {
          if (copy[(ny * W + nx) * 4 + 3] >= threshold) {
            touch = true
            break
          }
        }
      }
      if (touch) setPx(buf, x, y, outlineColor)
    }
  }
}

function drawLine(buf, x0, y0, x1, y1, c, thickness = 1) {
  const steps = Math.max(Math.abs(x1 - x0), Math.abs(y1 - y0), 1) * 2
  for (let s = 0; s <= steps; s++) {
    const px = x0 + ((x1 - x0) * s) / steps
    const py = y0 + ((y1 - y0) * s) / steps
    if (thickness <= 1) {
      setPx(buf, Math.round(px), Math.round(py), c)
    } else {
      const r = thickness / 2
      for (let dy = -Math.ceil(r); dy <= Math.ceil(r); dy++) {
        for (let dx = -Math.ceil(r); dx <= Math.ceil(r); dx++) {
          const ix = Math.round(px + dx), iy = Math.round(py + dy)
          if (Math.hypot(ix - px, iy - py) <= r) setPx(buf, ix, iy, c)
        }
      }
    }
  }
}

// Amber Twilight + Deep Indigo Outline Palette (aligned with dungeon.mjs & 03-atlas castle)
const PAL = {
  outline: hex('#111722'),
  pitDeep: hex('#0b1018'),
  pitMid: hex('#131b26'),

  slateDark: hex('#222c3a'),
  slateMid: hex('#374659'),
  slateLight: hex('#51657d'),
  slateHi: hex('#738aa3'),

  woodDark: hex('#4a2b19'),
  woodMid: hex('#6b4027'),
  woodLight: hex('#8c5736'),

  brassDark: hex('#8c5a18'),
  brassMid: hex('#d49533'),
  brassLight: hex('#ffd97d'),

  cyanDark: hex('#194e63'),
  cyanMid: hex('#2e8ca6'),
  cyanLight: hex('#7be0f2'),
  cyanBright: hex('#ccf8ff'),

  voidDark: hex('#271947'),
  voidMid: hex('#54368c'),
  voidLight: hex('#9b74db'),

  jadeDark: hex('#1b473e'),
  jadeMid: hex('#35826f'),
  jadeLight: hex('#7de0bf'),

  crimsonDark: hex('#5e1924'),
  crimsonMid: hex('#a82e3e'),
  crimsonLight: hex('#f26b6b'),
}

// 1. Rotation-safe smooth spiral vortexes (zero jagged edges when rotated)
function makeVortex({
  coreColor,
  armColor,
  outerColor,
  accentColor,
  arms = 3,
  twist = 3.2,
  runeRing = false,
}) {
  const buf = makeCanvas()
  const cx = 31.5, cy = 31.5
  const maxR = 29.5

  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      const dx = x - cx
      const dy = y - cy
      const r = Math.hypot(dx, dy)
      if (r > maxR) continue

      const rn = r / maxR
      const ang = Math.atan2(dy, dx)

      // Smooth radial envelope (0 at outer edge so rotation never clips/jags)
      const edgeFade = Math.max(0, 1 - rn * rn)
      const spiralPhase = ang * arms + rn * twist * Math.PI
      const wave = 0.5 + 0.5 * Math.cos(spiralPhase)
      const wave2 = 0.5 + 0.5 * Math.cos(ang * arms - rn * twist * 0.65 * Math.PI)

      // Subtle concentric rune ring at rn ~ 0.68
      let ringBoost = 0
      if (runeRing) {
        const ringDist = Math.abs(rn - 0.68)
        if (ringDist < 0.065) {
          const tick = 0.5 + 0.5 * Math.cos(ang * 12)
          ringBoost = (1 - ringDist / 0.065) * (0.35 + 0.65 * tick)
        }
      }

      const coreGlow = Math.exp(-rn * rn * 9.5)
      const armStrength = Math.pow(wave, 1.5) * 0.75 + wave2 * 0.25
      const alpha = clamp(255 * Math.min(1, edgeFade * (0.28 + 0.72 * armStrength + coreGlow * 0.8 + ringBoost * 0.45)))

      let col = mix(outerColor, armColor, armStrength)
      col = mix(col, coreColor, Math.min(1, coreGlow * 1.1))
      if (ringBoost > 0.2) {
        col = mix(col, accentColor, Math.min(1, ringBoost * 0.85))
      }
      setPx(buf, x, y, rgba(col[0], col[1], col[2], alpha))
    }
  }
  return buf
}

// 2. Farportal base (3x3 display_w/h carved ancient stone ring with amber-gold runes, transparent center)
function makeFarportalBase() {
  const buf = makeCanvas()
  const cx = 31.5, cy = 31.5
  const rOut = 29.0, rIn = 17.5

  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      const dx = x - cx, dy = y - cy
      const r = Math.hypot(dx, dy)
      if (r < rIn || r > rOut) continue

      const ang = Math.atan2(dy, dx)
      const lightDir = (-dx - dy) / (r + 1)

      // Outer & inner bevels
      let c
      if (r > rOut - 1.3 || r < rIn + 1.3) {
        c = PAL.outline
      } else if (r > rOut - 2.6 || r < rIn + 2.6) {
        c = lightDir > 0 ? PAL.slateHi : PAL.slateDark
      } else {
        // Carved radial stone segments
        const seg = Math.abs(((ang + Math.PI) / (Math.PI * 2)) * 8 % 1)
        if (seg < 0.045 || seg > 0.955) {
          c = PAL.outline
        } else {
          c = lightDir > 0.15 ? PAL.slateLight : lightDir < -0.25 ? PAL.slateDark : PAL.slateMid
        }
      }

      // 8 amber-gold rune nodes around mid-ring
      const rMid = (rOut + rIn) / 2
      if (Math.abs(r - rMid) < 1.9) {
        const node = Math.abs((((ang + Math.PI) / (Math.PI * 2)) * 8 + 0.5) % 1 - 0.5)
        if (node < 0.065) {
          c = Math.abs(r - rMid) < 0.9 && node < 0.03 ? PAL.brassLight : PAL.brassMid
        }
      }
      setPx(buf, x, y, c)
    }
  }
  return buf
}

// 3. Death door archway (dark slate & bone-cyan arch with eerie jade-gold threshold)
function makeDeathDoor() {
  const buf = makeCanvas()
  const cx = 31.5, archCy = 26
  const outerR = 19, innerR = 12

  for (let y = 7; y < 58; y++) {
    for (let x = 12; x < 52; x++) {
      const dx = x - cx
      const inArch = y < archCy
      const dist = Math.hypot(dx, y - archCy)
      const inOuter = inArch ? dist <= outerR : Math.abs(dx) <= outerR
      const inInner = inArch ? dist <= innerR : Math.abs(dx) <= innerR
      if (!inOuter) continue

      if (inInner) {
        // Eerie dark void inside arch + subtle jade threshold
        const edge = inArch ? (innerR - dist) : (innerR - Math.abs(dx))
        const glow = Math.max(0, 1 - edge / 4) * 0.45
        const c = mix(PAL.pitDeep, PAL.jadeMid, glow)
        setPx(buf, x, y, rgba(c[0], c[1], c[2], 235))
      } else {
        const isHi = dx < -2 || y < 14
        const seg = inArch ? Math.abs((Math.atan2(y - archCy, dx) * 4) % 1) < 0.08 : (y - archCy) % 9 === 0
        if (seg) {
          setPx(buf, x, y, PAL.outline)
        } else {
          setPx(buf, x, y, isHi ? PAL.slateHi : dx > 6 ? PAL.slateDark : PAL.slateMid)
        }
      }
    }
  }
  // Keystone skull/amber gem at top of arch
  for (let dy = -2; dy <= 2; dy++) {
    for (let dx = -2; dx <= 2; dx++) {
      if (Math.abs(dx) + Math.abs(dy) <= 2) {
        setPx(buf, 31 + dx, 10 + dy, dx === 0 && dy === 0 ? PAL.jadeLight : PAL.brassMid)
      }
    }
  }
  addOutline(buf, PAL.outline)
  return buf
}

// 4. Floor pentagram (crisp crimson-amber & bronze-gold ritual circle)
function makePentagram() {
  const buf = makeCanvas()
  const cx = 31.5, cy = 31.5
  const rOut = 26, rIn = 22.5

  // Outer ritual rings
  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      const r = Math.hypot(x - cx, y - cy)
      if (Math.abs(r - rOut) <= 1.1) {
        setPx(buf, x, y, PAL.brassMid)
      } else if (Math.abs(r - rIn) <= 0.9) {
        setPx(buf, x, y, PAL.crimsonMid)
      } else if (r < rIn && r > rIn - 2.5) {
        setPx(buf, x, y, rgba(PAL.crimsonDark[0], PAL.crimsonDark[1], PAL.crimsonDark[2], 120))
      }
    }
  }
  // 5-pointed star vertices
  const pts = []
  for (let i = 0; i < 5; i++) {
    const a = -Math.PI / 2 + (i * 2 * Math.PI) / 5
    pts.push([cx + Math.cos(a) * rIn, cy + Math.sin(a) * rIn])
  }
  for (let i = 0; i < 5; i++) {
    const a = pts[i]
    const b = pts[(i + 2) % 5]
    drawLine(buf, a[0], a[1], b[0], b[1], PAL.crimsonLight, 1.4)
  }
  // Amber center sigil
  for (let dy = -2; dy <= 2; dy++) {
    for (let dx = -2; dx <= 2; dx++) {
      if (Math.abs(dx) + Math.abs(dy) <= 2) {
        setPx(buf, 31 + dx, 31 + dy, dx === 0 && dy === 0 ? PAL.brassLight : PAL.brassMid)
      }
    }
  }
  addOutline(buf, PAL.outline, 190)
  return buf
}


// 6. Directional way_next arrows (2=S, 4=W, 6=E, 8=N)
function makeWayArrow(dir) {
  const buf = makeCanvas()
  const cx = 31.5, cy = 31.5
  // Rotated arrow SDF in local (u, v) where +u is arrow pointing direction
  for (let y = 8; y < 56; y++) {
    for (let x = 8; x < 56; x++) {
      const dx = x - cx, dy = y - cy
      let u = dx, v = dy
      if (dir === 2) { u = dy; v = -dx }
      else if (dir === 4) { u = -dx; v = -dy }
      else if (dir === 8) { u = -dy; v = dx }

      const inHead = u >= -2 && u <= 16 && Math.abs(v) <= (16 - u) * 0.92
      const inShaft = u >= -16 && u < -1 && Math.abs(v) <= 5.2
      if (inHead || inShaft) {
        // Upper-left light in screen space
        const hi = dx + dy < -2
        const edge = (inHead && Math.abs(v) > (16 - u) * 0.92 - 2) || (inShaft && Math.abs(v) > 3.6)
        let c = hi ? PAL.brassLight : PAL.brassMid
        if (edge && !hi) c = PAL.brassDark
        setPx(buf, x, y, c)
      }
    }
  }
  addOutline(buf, PAL.outline)
  return buf
}

// 7. Ladders (crystal & wooden, clear UP vs DOWN pit)
function makeLadder(up, crystal) {
  const buf = makeCanvas()
  const railA = crystal ? PAL.cyanMid : PAL.woodMid
  const railHi = crystal ? PAL.cyanLight : PAL.woodLight
  const railDark = crystal ? PAL.cyanDark : PAL.woodDark
  const rungHi = crystal ? PAL.cyanBright : PAL.brassLight
  const rungMid = crystal ? PAL.cyanLight : PAL.brassMid

  if (!up) {
    // DOWN: dark recessed stone pit with chiseled rim + ladder descending into pit
    for (let y = 12; y <= 53; y++) {
      for (let x = 14; x <= 49; x++) {
        const isRim = x <= 17 || x >= 46 || y <= 15 || y >= 50
        if (isRim) {
          const isHi = x <= 17 || y <= 15
          setPx(buf, x, y, isHi ? (crystal ? PAL.cyanMid : PAL.slateHi) : PAL.slateDark)
        } else {
          const depth = (y - 16) / 34
          setPx(buf, x, y, depth > 0.45 ? PAL.pitDeep : PAL.pitMid)
        }
      }
    }
    // Corner bronze/crystal studs
    for (const [sx, sy] of [[15, 13], [48, 13], [15, 51], [48, 51]]) {
      setPx(buf, sx, sy, crystal ? PAL.cyanBright : PAL.brassLight)
    }
  }

  const yTop = up ? 10 : 18
  const yBot = up ? 54 : 50
  // Two vertical rails
  for (let y = yTop; y <= yBot; y++) {
    for (const rx of [22, 39]) {
      setPx(buf, rx, y, railHi)
      setPx(buf, rx + 1, y, railA)
      setPx(buf, rx + 2, y, railDark)
    }
  }
  // Rungs
  for (let ry = yTop + 5; ry <= yBot - 4; ry += 7) {
    const fade = !up && ry > 36
    for (let x = 23; x <= 40; x++) {
      setPx(buf, x, ry, fade ? railDark : rungHi)
      setPx(buf, x, ry + 1, fade ? PAL.pitMid : rungMid)
    }
  }
  // UP indicator: warm gold / bright crystal crown at top
  if (up) {
    for (let dy = 0; dy < 3; dy++) {
      for (let dx = -3 + dy; dx <= 3 - dy; dx++) {
        setPx(buf, 31 + dx, 6 - dy, crystal ? PAL.cyanBright : PAL.brassLight)
      }
    }
  }
  addOutline(buf, PAL.outline)
  return buf
}

// 8. Stairs (UP ascending steps vs DOWN descending dark stairwell; wild has golden sun crest)
function makeStair(up, wild = false) {
  const buf = makeCanvas()
  if (up) {
    // Ascending stone flight rising toward upper-right with warm gold top glow
    for (let step = 0; step < 5; step++) {
      const x0 = 12 + step * 5
      const x1 = 50 - step * 1
      const y0 = 46 - step * 8
      const h = 7
      for (let y = y0; y < y0 + h; y++) {
        for (let x = x0; x <= x1; x++) {
          if (y === y0) setPx(buf, x, y, step === 4 ? PAL.brassLight : PAL.slateHi)
          else if (y === y0 + 1) setPx(buf, x, y, step === 4 ? PAL.brassMid : PAL.slateLight)
          else if (y >= y0 + h - 2) setPx(buf, x, y, PAL.slateDark)
          else setPx(buf, x, y, PAL.slateMid)
        }
      }
    }
    if (wild) {
      // Sunburst / world-exit amber crest at top step
      for (let dy = -2; dy <= 2; dy++) {
        for (let dx = -2; dx <= 2; dx++) {
          if (Math.abs(dx) + Math.abs(dy) <= 2) {
            setPx(buf, 32 + dx, 9 + dy, dx === 0 && dy === 0 ? PAL.brassLight : PAL.brassMid)
          }
        }
      }
    }
  } else {
    // Descending stairwell into deep cyan-indigo pit
    for (let y = 12; y <= 53; y++) {
      for (let x = 12; x <= 51; x++) {
        const isWall = x <= 16 || x >= 47 || y <= 16
        if (isWall) {
          setPx(buf, x, y, x <= 16 || y <= 16 ? PAL.slateHi : PAL.slateDark)
        } else {
          setPx(buf, x, y, PAL.pitDeep)
        }
      }
    }
    // Descending steps getting darker as they go down
    for (let step = 0; step < 4; step++) {
      const y0 = 18 + step * 8
      const t = step / 3
      const topC = mix(PAL.slateLight, PAL.pitMid, t)
      const frontC = mix(PAL.slateDark, PAL.pitDeep, t)
      for (let y = y0; y < y0 + 7; y++) {
        for (let x = 18; x <= 45; x++) {
          setPx(buf, x, y, y < y0 + 3 ? topC : frontC)
        }
      }
    }
    // Bronze corner studs on stairwell rim
    setPx(buf, 14, 14, PAL.brassLight)
    setPx(buf, 49, 14, PAL.brassMid)
  }
  addOutline(buf, PAL.outline)
  return buf
}


export function gates(put) {
  // 9 portals / vortexes / rituals
  put('death_door_01.png', Buffer.from(makeDeathDoor()))
  put('death_door_swirl.png', Buffer.from(makeVortex({
    coreColor: PAL.jadeLight,
    armColor: PAL.jadeMid,
    outerColor: PAL.pitDeep,
    accentColor: PAL.brassLight,
    arms: 3,
    twist: 3.0,
  })))
  put('farportal-base.png', Buffer.from(makeFarportalBase()))
  put('farportal-blue-vortex.png', Buffer.from(makeVortex({
    coreColor: PAL.cyanBright,
    armColor: PAL.cyanMid,
    outerColor: PAL.cyanDark,
    accentColor: PAL.brassLight,
    arms: 4,
    twist: 3.4,
    runeRing: true,
  })))
  put('farportal-void-vortex.png', Buffer.from(makeVortex({
    coreColor: PAL.voidLight,
    armColor: PAL.voidMid,
    outerColor: PAL.voidDark,
    accentColor: PAL.brassMid,
    arms: 3,
    twist: -3.2,
    runeRing: true,
  })))
  put('floor_pentagram.png', Buffer.from(makePentagram()))
  put('temporal_instability_blue.png', Buffer.from(makeVortex({
    coreColor: PAL.cyanBright,
    armColor: PAL.cyanLight,
    outerColor: PAL.slateDark,
    accentColor: PAL.brassMid,
    arms: 2,
    twist: 3.8,
    runeRing: true,
  })))
  put('temporal_instability_yellow.png', Buffer.from(makeVortex({
    coreColor: PAL.brassLight,
    armColor: PAL.brassMid,
    outerColor: PAL.woodDark,
    accentColor: PAL.cyanLight,
    arms: 2,
    twist: 3.8,
    runeRing: true,
  })))
  put('wormhole.png', Buffer.from(makeVortex({
    coreColor: PAL.cyanBright,
    armColor: PAL.voidLight,
    outerColor: PAL.pitDeep,
    accentColor: PAL.brassLight,
    arms: 5,
    twist: 3.6,
  })))

  // 4 directional arrows
  put('way_next_2.png', Buffer.from(makeWayArrow(2)))
  put('way_next_4.png', Buffer.from(makeWayArrow(4)))
  put('way_next_6.png', Buffer.from(makeWayArrow(6)))
  put('way_next_8.png', Buffer.from(makeWayArrow(8)))

  // 4 ladders + 3 stairs
  put('crystal_ladder_down.png', Buffer.from(makeLadder(false, true)))
  put('crystal_ladder_up.png', Buffer.from(makeLadder(true, true)))
  put('ladder_down.png', Buffer.from(makeLadder(false, false)))
  put('ladder_up.png', Buffer.from(makeLadder(true, false)))
  put('stair_down.png', Buffer.from(makeStair(false, false)))
  put('stair_up.png', Buffer.from(makeStair(true, false)))
  put('stair_up_wild.png', Buffer.from(makeStair(true, true)))
}
