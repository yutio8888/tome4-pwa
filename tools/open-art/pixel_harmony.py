#!/usr/bin/env python3
"""
ToME Open Art Pack — Unified 64x64 Pixel Harmony & Native 64x64 Contour-Nudge Module
====================================================================================
Implements Astra Route D (Scene A — 64x64 Refined Hybrid):
  1. Lossless 1:1 Wesnoth Pipeline (W2 Harmony):
     - Strips Wesnoth's fuzzy ground shadow and hardens sprite body alpha to 255.
     - Zero LANCZOS resampling whenever a sprite's true body bbox fits inside target bounds
       (true for >90% of 72x72 Wesnoth units!).
     - Clean premultiplied BOX + hard-alpha scaling only when genuinely required (e.g. 90x90 bear,
       143x155 dragon, or 64x128 tall bosses).
     - Subtle 45-deg top-left warm/cool key harmony, chroma-guarded saturation lift, gentle noise
       quantization, crisp 1px dark-tinted silhouette outline, and crisp pixel-art contact shadow.
  2. Native 64x64 pixelfx-Inspired Contour-Nudge + Sel-Out Generators (100% original GPLv3 code):
     - Asymmetric Organic Jellies (6 colors)
     - Asymmetric Creeping Bubbling Oozes (5 colors)
     - Menacing Hooded Spectral Undead (Banshee, Dread, Dreadmaster)
     - Asymmetrical Thorny Poison Ivy
     - Crisp Coiled Worm Masses (2 colors)
     - Hard-Alpha Swarm Cleanup
"""

from __future__ import annotations

import math
from typing import Callable, Dict, List, Optional, Sequence, Tuple

from PIL import Image, ImageDraw

# Official Battle for Wesnoth 19-color magenta team-color palette (for zero-leak guard)
WESNOTH_TC_MAGENTA_HEX = [
    "F49AC1", "3F0016", "55002A", "690039", "7B0045", "8C0051", "9E005D",
    "B10069", "C30074", "D6007F", "EC008C", "EE3D96", "EF5BA1", "F172AC",
    "F287B6", "F6ADCD", "F8C1D9", "FAD5E5", "FDE9F1",
]
WESNOTH_TC_MAGENTA = {
    (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))
    for h in WESNOTH_TC_MAGENTA_HEX
}


def clamp_u8(v: float) -> int:
    return 0 if v <= 0 else (255 if v >= 255 else int(round(v)))


def hex_rgb(s: str) -> Tuple[int, int, int]:
    s = s.lstrip("#")
    return (int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16))


def scrub_magenta(img: Image.Image) -> Image.Image:
    """Nudge any accidental RGB triplet matching Wesnoth TC magenta by +1/+2 G."""
    im = img.convert("RGBA")
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a > 0 and (r, g, b) in WESNOTH_TC_MAGENTA:
                px[x, y] = (r, min(255, g + 2), b, a)
    return im


# ---------------------------------------------------------------------------
# 1. Lossless 1:1 Wesnoth W2 Harmony Pipeline
# ---------------------------------------------------------------------------

def strip_wesnoth_shadow_hard(img: Image.Image, alpha_cut: int = 128) -> Image.Image:
    """
    Removes Wesnoth's semi-transparent ground shadow & anti-aliased fringe,
    and hardens sprite body alpha to 255 so tight_crop reads the TRUE body bbox
    with ZERO blurry mid-alpha halo pixels!
    """
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            if a < 205 and max(r, g, b) <= 68:
                px[x, y] = (0, 0, 0, 0)
            elif a < alpha_cut:
                px[x, y] = (0, 0, 0, 0)
            else:
                px[x, y] = (r, g, b, 255)
    return im


def _premul_box_resize_hard(cr: Image.Image, nw: int, nh: int, alpha_thresh: int = 115) -> Image.Image:
    """Premultiplied BOX resize followed by hard alpha cutoff -> zero blurry mid-alpha fringes."""
    cw, ch = cr.size
    if nw > cw or nh > ch:
        # Clean integer 2x NEAREST before BOX downsample keeps pixel edges razor sharp
        up_k = max(2, int(math.ceil(max(nw / cw, nh / ch))))
        src = cr.resize((cw * up_k, ch * up_k), Image.Resampling.NEAREST)
    else:
        src = cr
    sw, sh = src.size
    pm = Image.new("RGBA", (sw, sh))
    ps, pp = src.load(), pm.load()
    for y in range(sh):
        for x in range(sw):
            r, g, b, a = ps[x, y]
            fa = a / 255.0
            pp[x, y] = (int(r * fa), int(g * fa), int(b * fa), a)
    rs = pm.resize((nw, nh), Image.Resampling.BOX)
    pr = rs.load()
    out = Image.new("RGBA", (nw, nh), (0, 0, 0, 0))
    po = out.load()
    for y in range(nh):
        for x in range(nw):
            r, g, b, a = pr[x, y]
            if a >= alpha_thresh:
                inv = 255.0 / max(1, a)
                nr, ng, nb = clamp_u8(r * inv), clamp_u8(g * inv), clamp_u8(b * inv)
                if (nr, ng, nb) in WESNOTH_TC_MAGENTA:
                    ng = min(255, ng + 2)
                po[x, y] = (nr, ng, nb, 255)
    return out


def lossless_fit_unit(
    img: Image.Image,
    max_w: int,
    max_h: int,
    *,
    allow_upscale: bool = False,
    max_aspect_adjust: float = 1.05,
    max_upscale_ratio: float = 1.35,
) -> Image.Image:
    """
    Crops tight body bbox and keeps 100% lossless 1:1 native pixels whenever
    the body fits within (max_w, max_h) and allow_upscale is False!
    When scaling is genuinely needed, uses premultiplied BOX + hard alpha (zero LANCZOS blur!).
    """
    bb = img.getbbox()
    cr = img.crop(bb) if bb else img.copy()
    cw, ch = cr.size
    if not allow_upscale and cw <= max_w and ch <= max_h:
        return scrub_magenta(cr)
    sx = max_w / max(1, cw)
    sy = max_h / max(1, ch)
    base = min(sx, sy)
    if not allow_upscale:
        base = min(1.0, base)
    else:
        base = min(max_upscale_ratio, base)
    eff_sx = min(sx, base * max_aspect_adjust) if allow_upscale else base
    eff_sy = min(sy, base * max_aspect_adjust) if allow_upscale else base
    nw = max(1, int(round(cw * eff_sx)))
    nh = max(1, int(round(ch * eff_sy)))
    if nw == cw and nh == ch:
        return scrub_magenta(cr)
    return _premul_box_resize_hard(cr, nw, nh)


def apply_w2_harmony(
    spr: Image.Image,
    *,
    luma_lift: float = 0.025,
    sat_mul: float = 1.08,
    key_strength: float = 0.12,
    step: int = 10,
) -> Image.Image:
    """
    Material-aware W2 harmony pass:
      - Gentle 45-deg top-left warm key / bottom-right cool shadow hue-shift
      - Chroma-guarded saturation lift (keeps neutral greys/bones/steel clean!)
      - Mild value-step cleanup reduces noisy single-bit mud without crushing hand-drawn faces
    """
    im = spr.convert("RGBA").copy()
    w, h = im.size
    px = im.load()
    for y in range(h):
        uy = y / max(1, h - 1)
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            ux = x / max(1, w - 1)
            key = (0.5 - ux) * 0.45 + (0.5 - uy) * 0.55

            rr = r + luma_lift * 255.0
            gg = g + luma_lift * 255.0
            bb = b + luma_lift * 255.0

            mul = 1.0 + key * key_strength
            rr *= mul * (1.025 if key > 0 else 0.965)
            gg *= mul * (1.010 if key > 0 else 0.985)
            bb *= mul * (0.975 if key > 0 else 1.050)

            chroma = max(rr, gg, bb) - min(rr, gg, bb)
            luma = 0.299 * rr + 0.587 * gg + 0.114 * bb
            if luma > 24.0 and chroma > 18.0:
                rr = luma + (rr - luma) * sat_mul
                gg = luma + (gg - luma) * sat_mul
                bb = luma + (bb - luma) * sat_mul

            if step > 1:
                qr = clamp_u8(round(rr / step) * step)
                qg = clamp_u8(round(gg / step) * step)
                qb = clamp_u8(round(bb / step) * step)
            else:
                qr, qg, qb = clamp_u8(rr), clamp_u8(gg), clamp_u8(bb)

            if (qr, qg, qb) in WESNOTH_TC_MAGENTA:
                qg = min(255, qg + 4)
            px[x, y] = (qr, qg, qb, 255)
    return im


def apply_tinted_outline_hard(
    canvas: Image.Image,
    outline_rgb: Tuple[int, int, int] = (18, 15, 28),
    outline_alpha: int = 230,
) -> Image.Image:
    """Crisp 1px dark-tinted 4-neighbor outer contour on transparent pixels adjacent to body."""
    W, H = canvas.size
    src = canvas.load()
    out = canvas.copy()
    dst = out.load()
    for y in range(H):
        for x in range(W):
            if src[x, y][3] > 0:
                continue
            for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1)):
                xx, yy = x + dx, y + dy
                if 0 <= xx < W and 0 <= yy < H and src[xx, yy][3] >= 220:
                    dst[x, y] = (*outline_rgb, outline_alpha)
                    break
    return out


def paste_crisp_pixel_shadow(
    canvas: Image.Image,
    cx: int,
    foot_y: int,
    rx: float,
    ry: float,
    *,
    alpha_core: int = 128,
    alpha_rim: int = 72,
) -> None:
    """Crisp pixel-art two-step elliptical contact shadow (ZERO Gaussian blur halo!)."""
    W, H = canvas.size
    rx = max(5.0, float(rx))
    ry = max(3.0, float(ry))
    ov = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = ov.load()
    x0 = max(0, int(cx - rx - 1))
    x1 = min(W - 1, int(cx + rx + 1))
    y0 = max(0, int(foot_y - ry - 1))
    y1 = min(H - 1, int(foot_y + ry + 1))
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            d = ((x - cx) / rx) ** 2 + ((y - foot_y) / ry) ** 2
            if d <= 1.0:
                px[x, y] = (16, 14, 26, alpha_core if d <= 0.65 else alpha_rim)
    canvas.alpha_composite(ov, (0, 0))


def place_unit_w2(
    sprite: Image.Image,
    *,
    canvas_size: Tuple[int, int] = (64, 64),
    foot_margin: int = 4,
    max_w: Optional[int] = None,
    max_h: Optional[int] = None,
    shadow_rx: int = 18,
    ring_fn: Optional[Callable[[Image.Image, int, int], None]] = None,
    luma_lift: float = 0.025,
    sat_mul: float = 1.08,
    add_outline: bool = True,
    allow_upscale: bool = False,
) -> Image.Image:
    """
    Drop-in replacement for place_unit_in_tile implementing lossless 1:1 W2 harmony.
    """
    W, H = canvas_size
    mw = max_w if max_w is not None else W - 4
    mh = max_h if max_h is not None else H - foot_margin - 2

    cleaned = strip_wesnoth_shadow_hard(sprite)
    spr = lossless_fit_unit(cleaned, mw, mh, allow_upscale=allow_upscale)
    spr = apply_w2_harmony(spr, luma_lift=luma_lift, sat_mul=sat_mul)

    fg = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    cx = W // 2
    foot_y = H - foot_margin
    ox = cx - spr.width // 2
    oy = max(1, foot_y - spr.height)
    fg.paste(spr, (ox, oy))
    if add_outline:
        fg = apply_tinted_outline_hard(fg, outline_rgb=(18, 15, 28), outline_alpha=230)

    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    if shadow_rx > 0:
        eff_rx = min(shadow_rx, max(10, int(spr.width * 0.44)))
        paste_crisp_pixel_shadow(canvas, cx, min(H - 2, foot_y - 1), eff_rx, max(4, int(eff_rx * 0.30)))
    if ring_fn is not None:
        ring_fn(canvas, cx, foot_y - 4)
    canvas.alpha_composite(fg, (0, 0))
    return scrub_magenta(canvas)


# ---------------------------------------------------------------------------
# 2. Native 64x64 pixelfx-Inspired Contour-Nudge + Sel-Out Generators
# ---------------------------------------------------------------------------

class PixelGrid64:
    """Lightweight 64x64 local-coordinate pixel grid with Sel-Out directional outline."""
    def __init__(self, x0: int = -32, y0: int = -58, w: int = 64, h: int = 64):
        self.x0 = x0
        self.y0 = y0
        self.w = w
        self.h = h
        self.buf: List[Optional[Tuple[int, int, int]]] = [None] * (w * h)

    def set(self, x: int, y: int, rgb: Tuple[int, int, int]) -> None:
        ix = x - self.x0
        iy = y - self.y0
        if 0 <= ix < self.w and 0 <= iy < self.h:
            self.buf[iy * self.w + ix] = rgb

    def get(self, x: int, y: int) -> Optional[Tuple[int, int, int]]:
        ix = x - self.x0
        iy = y - self.y0
        if 0 <= ix < self.w and 0 <= iy < self.h:
            return self.buf[iy * self.w + ix]
        return None

    def shade(self, x0: int, y0: int, x1: int, y1: int, fn: Callable[[float, float], Optional[Tuple[int, int, int]]]) -> None:
        for y in range(int(math.floor(y0)), int(math.floor(y1)) + 1):
            for x in range(int(math.floor(x0)), int(math.floor(x1)) + 1):
                c = fn(x + 0.5, y + 0.5)
                if c is not None:
                    self.set(x, y, c)

    def ellipse(self, cx: float, cy: float, rx: float, ry: float, fn) -> None:
        if rx <= 0 or ry <= 0:
            return
        for y in range(int(math.floor(cy - ry)) - 1, int(math.ceil(cy + ry)) + 2):
            for x in range(int(math.floor(cx - rx)) - 1, int(math.ceil(cx + rx)) + 2):
                nx = (x + 0.5 - cx) / rx
                ny = (y + 0.5 - cy) / ry
                if nx * nx + ny * ny <= 1.0:
                    c = fn(nx, ny) if callable(fn) else fn
                    if c is not None:
                        self.set(x, y, c)

    def tube(self, pts: Sequence[Tuple[float, float]], r_fn, c_fn) -> None:
        n_seg = len(pts) - 1
        for k in range(n_seg):
            ax, ay = pts[k]
            bx, by = pts[k + 1]
            L = max(1.0, math.hypot(bx - ax, by - ay))
            steps = max(2, int(math.ceil(L * 2.0)))
            for s in range(steps + 1):
                frac = s / steps
                u = (k + frac) / max(1, n_seg)
                px0 = ax + (bx - ax) * frac
                py0 = ay + (by - ay) * frac
                rr = r_fn(u) if callable(r_fn) else float(r_fn)
                if rr < 0.75:
                    c = c_fn(u, 0.0) if callable(c_fn) else c_fn
                    if c is not None:
                        self.set(int(round(px0)), int(round(py0)), c)
                    continue
                for y in range(int(math.floor(py0 - rr)) - 1, int(math.ceil(py0 + rr)) + 2):
                    for x in range(int(math.floor(px0 - rr)) - 1, int(math.ceil(px0 + rr)) + 2):
                        d = math.hypot(x + 0.5 - px0, y + 0.5 - py0) / rr
                        if d <= 1.0:
                            c = c_fn(u, d) if callable(c_fn) else c_fn
                            if c is not None:
                                self.set(x, y, c)

    def line(self, x0: float, y0: float, x1: float, y1: float, rgb: Tuple[int, int, int]) -> None:
        n = max(1, int(math.ceil(max(abs(x1 - x0), abs(y1 - y0)))))
        for i in range(n + 1):
            t = i / n
            self.set(int(round(x0 + (x1 - x0) * t)), int(round(y0 + (y1 - y0) * t)), rgb)

    def outline_selout(self, pick_fn: Callable[[int, int, float, float], Optional[Tuple[int, int, int]]]) -> None:
        """4-neighbor directional Sel-Out outline based on outward normal (nx, ny)."""
        src = list(self.buf)
        w, h = self.w, self.h
        for iy in range(h):
            for ix in range(w):
                if src[iy * w + ix] is not None:
                    continue
                nx = 0.0
                ny = 0.0
                hit = False
                for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1)):
                    jx, jy = ix + dx, iy + dy
                    if 0 <= jx < w and 0 <= jy < h and src[jy * w + jx] is not None:
                        hit = True
                        nx -= dx
                        ny -= dy
                if hit:
                    c = pick_fn(ix + self.x0, iy + self.y0, nx, ny)
                    if c is not None:
                        self.buf[iy * w + ix] = c

    def to_image_with_shadow(self, shadow_y_off: int = 1, shadow_rx_frac: float = 0.44) -> Image.Image:
        fg = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        px = fg.load()
        x0, x1, y1 = self.w, -1, -1
        for iy in range(self.h):
            for ix in range(self.w):
                c = self.buf[iy * self.w + ix]
                if c is not None:
                    r, g, b = c
                    if (r, g, b) in WESNOTH_TC_MAGENTA:
                        g = min(255, g + 2)
                    px[ix, iy] = (r, g, b, 255)
                    if ix < x0:
                        x0 = ix
                    if ix > x1:
                        x1 = ix
                    if iy > y1:
                        y1 = iy
        if x1 < x0:
            return fg
        out = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        cx = int(round((x0 + x1) * 0.5))
        fy = min(self.h - 2, y1 + shadow_y_off)
        rx = max(10.0, (x1 - x0) * shadow_rx_frac)
        ry = max(4.0, rx * 0.27)
        paste_crisp_pixel_shadow(out, cx, fy, rx, ry)
        out.alpha_composite(fg, (0, 0))
        return out


# 7-step hue-shifted pixel-art ramps (0=deepest ink, 1=dark sel-out, 2=shadow crescent, 3=mid, 4=lit mid, 5=caustic/bright, 6=specular)
JELLY_RAMPS: Dict[str, List[Tuple[int, int, int]]] = {
    "green":    [hex_rgb(h) for h in ("#081c1a", "#0f3b30", "#176347", "#269952", "#52cc56", "#a2f06a", "#ecffd4")],
    "red":      [hex_rgb(h) for h in ("#2b0914", "#5c1122", "#911b2c", "#cc2e3d", "#eb5852", "#ff9d82", "#ffe6dc")],
    "blue":     [hex_rgb(h) for h in ("#0a1530", "#142c61", "#1e4e9c", "#2d7dd2", "#58b0f0", "#a6e2ff", "#eaf8ff")],
    "white":    [hex_rgb(h) for h in ("#262c3d", "#49546b", "#75839c", "#a7b5cc", "#d0dceb", "#ebf2fa", "#ffffff")],
    "yellow":   [hex_rgb(h) for h in ("#331d07", "#693e0e", "#a36716", "#d99b1e", "#f5ca3b", "#ffeb82", "#fffbe0")],
    "darkgrey": [hex_rgb(h) for h in ("#0d0d14", "#212330", "#3a3e52", "#5c627a", "#858da8", "#b4bdd6", "#e4e9f5")],
}

OOZE_RAMPS: Dict[str, List[Tuple[int, int, int]]] = {
    "green":   JELLY_RAMPS["green"],
    "blue":    JELLY_RAMPS["blue"],
    "white":   JELLY_RAMPS["white"],
    "yellow":  JELLY_RAMPS["yellow"],
    "crimson": JELLY_RAMPS["red"],
}


def build_jelly_native64(color_key: str, seed_offset: int = 0) -> Image.Image:
    """
    Native 64x64 Asymmetric Organic Jelly (contour-nudge shading + Sel-Out outline).
    Plump quivering translucent dome with organic lean, creeping ground skirt,
    internal digestive nucleus, 3 crisp bubbles, wet top-left specular streak & floor caustic!
    """
    C = JELLY_RAMPS.get(color_key, JELLY_RAMPS["green"])
    core_col = (
        clamp_u8(C[1][0] * 0.6 + C[2][0] * 0.4),
        clamp_u8(C[1][1] * 0.6 + C[2][1] * 0.4),
        clamp_u8(C[1][2] * 0.6 + C[2][2] * 0.4),
    )
    lean_sign = -1.0 if (seed_offset % 2 == 0) else 1.0
    phase = seed_offset * 0.9

    g = PixelGrid64(-32, -58, 64, 64)

    def inside(x: float, y: float) -> bool:
        if y > -2.0 or y < -46.0:
            return False
        v = (-2.0 - y) / 42.0
        lean_x = lean_sign * (3.6 * math.sin(v * math.pi * 0.85) - 1.3 * math.sin(v * 6.2 + phase))
        base_l = 21.0 + (3.2 if lean_sign < 0 else 1.8) * math.exp(-v * 6.5)
        base_r = 19.2 + (1.8 if lean_sign < 0 else 3.2) * math.exp(-v * 5.2) + 1.5 * math.sin(v * 4.2 + phase)
        arch = 1.0 + 0.08 * (1.0 - v / 0.30) if v < 0.30 else math.sqrt(max(0.0, 1.0 - ((v - 0.30) / 0.72) ** 1.9))
        dx = x - lean_x
        base_drop = -2.0 - 1.4 * max(0.0, math.sin(x * 0.32 + 0.8 + phase))
        if y > base_drop:
            return False
        return (-base_l * arch) <= dx <= (base_r * arch)

    lx, ly = -11.0, -33.0
    def lit(x: float, y: float, k: float) -> bool:
        return inside(lx + (x - lx) / k, ly + (y - ly) / k)

    def shade_px(x: float, y: float) -> Optional[Tuple[int, int, int]]:
        if not inside(x, y):
            return None
        v = (-2.0 - y) / 42.0
        i = 5 if lit(x, y, 0.42) else (4 if lit(x, y, 0.72) else 3)
        # Floor caustic glow pooled inside lower rim
        if v < 0.24 and inside(x, y + 2.5):
            i = 5 if not inside(x, y + 4.5) else (4 if v < 0.14 else i)
        # Contour-nudge shadow crescent on right/bottom-right
        if not inside(x + 4.2, y + 4.2):
            i = 2
        if not inside(x + 2.0, y + 2.2) and x > 4.0:
            i = 1
        # Darker suspended internal nucleus
        core_d = math.hypot((x - 1.5 * -lean_sign) / 7.2, (y + 18.0) / 5.8)
        if core_d < 1.0:
            return C[1] if core_d < 0.55 else core_col
        # Wet glossy contour streak on top-left
        if (not inside(x - 3.6, y - 3.6)) and inside(x - 1.5, y - 1.5) and x < -3.0 and -40.0 < y < -24.0:
            i = 6
        if math.hypot(x + 11.2, y + 23.0) < 2.1:
            i = 6
        # 3 crisp suspended internal bubbles
        if math.hypot(x - 7.5, y + 14.5) < 3.0:
            i = 6 if math.hypot(x - 6.6, y + 15.6) < 1.3 else 2
        if math.hypot(x + 8.0, y + 11.0) < 2.2:
            i = 6 if math.hypot(x + 7.4, y + 11.7) < 1.0 else 5
        if math.hypot(x - 1.5, y + 29.0) < 1.8:
            i = 5
        return C[i]

    g.shade(-28, -48, 28, 0, shade_px)
    # Trailing ground slime droplet
    drop_x = -23.0 if lean_sign < 0 else 23.0
    g.ellipse(drop_x, -4.5, 2.5, 1.5, lambda nx, ny: C[5] if nx + ny < -0.2 else C[3])
    g.outline_selout(lambda x, y, nx, ny: C[1] if nx + ny < -0.5 else C[0])
    return g.to_image_with_shadow(shadow_y_off=1, shadow_rx_frac=0.44)


def build_ooze_native64(color_key: str, seed_offset: int = 0) -> Image.Image:
    """
    Native 64x64 Asymmetric Creeping Bubbling Ooze Puddle (contour-nudge + Sel-Out).
    Unmistakably flat & sprawling compared to the tall Jelly dome, with creeping pseudopods
    and glossy rising gas bubbles!
    """
    C = OOZE_RAMPS.get(color_key, OOZE_RAMPS["green"])
    flip = -1.0 if (seed_offset % 2 == 1) else 1.0
    g = PixelGrid64(-32, -56, 64, 64)

    # Wide creeping puddle lobes (cx, cy, rx, ry)
    lobes = [
        (0.0,         -11.5, 22.0, 10.5),   # central sprawling puddle
        (-18.5 * flip, -7.0,  9.5,  5.2),   # creeping left pseudopod
        (19.0 * flip,  -8.0,  8.8,  4.8),   # creeping right pseudopod
        (-7.5 * flip,  -4.5,  9.0,  4.5),   # front drip
        (8.0 * flip,   -5.0,  8.5,  4.4),   # front-right drip
        (-6.0 * flip, -17.5, 11.0,  7.2),   # rear-left rising ooze swell
        (7.5 * flip,  -16.0, 10.0,  6.4),   # rear-right rising ooze swell
    ]

    def inside(x: float, y: float) -> bool:
        for lx0, ly0, rx, ry in lobes:
            if ((x - lx0) / rx) ** 2 + ((y - ly0) / ry) ** 2 <= 1.0:
                return True
        return False

    lx, ly = -9.0, -21.0
    def lit(x: float, y: float, k: float) -> bool:
        return inside(lx + (x - lx) / k, ly + (y - ly) / k)

    def shade_puddle(x: float, y: float) -> Optional[Tuple[int, int, int]]:
        if not inside(x, y):
            return None
        i = 5 if lit(x, y, 0.48) else (4 if lit(x, y, 0.78) else 3)
        if y > -7.5 and inside(x, y + 2.0):
            i = 4 if i < 4 else i
        if not inside(x + 4.0, y + 3.6):
            i = 2
        if not inside(x + 2.0, y + 1.8) and (x > 2.0 or y > -5.0):
            i = 1
        if (not inside(x - 3.0, y - 2.8)) and inside(x - 1.2, y - 1.2) and y < -14.0 and x < 4.0:
            i = 6
        return C[i]

    g.shade(-30, -28, 30, 2, shade_puddle)

    # 3 distinct rising glossy ooze bubbles on top of the puddle!
    bubbles = [
        (-8.0 * flip, -21.5, 5.8, 5.2),
        (8.5 * flip,  -18.5, 4.6, 4.2),
        (0.5 * flip,  -11.5, 3.8, 3.3),
    ]
    for bx, by, brx, bry in bubbles:
        def b_fn(nx: float, ny: float) -> Tuple[int, int, int]:
            d = math.hypot(nx, ny)
            if nx < -0.15 and ny < -0.15 and d < 0.65:
                return C[6]
            if nx + ny > 0.65:
                return C[1]
            if nx + ny > 0.20:
                return C[2]
            return C[5] if d < 0.72 else C[4]
        g.ellipse(bx, by, brx, bry, b_fn)
        # Tiny 1px dark rim under bubble base for crisp separation
        for dx in range(int(-brx), int(brx) + 1):
            t = dx / max(1.0, brx)
            if abs(t) < 0.85:
                ry_off = math.sqrt(max(0.0, 1.0 - t * t)) * bry
                g.set(int(round(bx + dx)), int(round(by + ry_off + 0.5)), C[1])

    # Two tiny detached outer slime droplets
    g.ellipse(-25.5 * flip, -4.0, 2.2, 1.3, lambda nx, ny: C[5] if nx + ny < 0 else C[3])
    g.ellipse(24.5 * flip, -12.5, 1.8, 1.2, lambda nx, ny: C[4] if nx + ny < 0 else C[2])
    g.outline_selout(lambda x, y, nx, ny: C[1] if nx + ny < -0.5 else C[0])
    return g.to_image_with_shadow(shadow_y_off=1, shadow_rx_frac=0.46)


def build_spectral_native64(variant: str = "banshee") -> Image.Image:
    """
    Native 64x64 Menacing Hooded Spectral Undead (contour-nudge drapery + outstretched claws + Sel-Out):
      - banshee:     Icy teal-cyan wailing hooded banshee with 4 ragged spectral cloak tails & claws
      - dread:       Deep violet-indigo shrouded dread wraith with jagged hood & piercing violet eyes
      - dreadmaster: Crowned crimson-shadow dreadmaster with horned shadow crown & burning eyes
    """
    if variant == "dread":
        C = [hex_rgb(h) for h in ("#120a24", "#26144a", "#45237a", "#6e3ca8", "#9e68d4", "#d0aef5", "#f4ebff")]
        EYE = hex_rgb("#e07aff")
        VOID = hex_rgb("#0b0617")
    elif variant == "dreadmaster":
        C = [hex_rgb(h) for h in ("#1a0812", "#3b0f20", "#69192e", "#9e263b", "#d14752", "#ff8c78", "#ffded4")]
        EYE = hex_rgb("#ffdc5e")
        VOID = hex_rgb("#10050c")
    else:  # banshee
        C = [hex_rgb(h) for h in ("#0e1222", "#1a2847", "#2b4d78", "#4d85b0", "#82c2e6", "#c6eeff", "#f2fcff")]
        EYE = hex_rgb("#7affec")
        VOID = hex_rgb("#0b0a18")

    g = PixelGrid64(-32, -59, 64, 64)
    wider = 1.08 if variant == "dreadmaster" else 1.0
    sway_dir = 1.0 if variant == "dread" else -1.0

    def inside(x: float, y: float) -> bool:
        if y < -54.0 or y > -3.0:
            return False
        t = (y + 54.0) / 51.0
        sway = sway_dir * (5.2 * (t * t) - 1.8 * math.sin(t * 5.0))
        dx = x - sway
        if t < 0.22:
            hw = (2.5 + (t / 0.22) * 11.5) * wider
        elif t < 0.68:
            hw = (14.0 + ((t - 0.22) / 0.46) * 5.5 + math.sin(t * 11.0) * 1.4) * wider
        else:
            u = (t - 0.68) / 0.32
            hw = 19.5 * wider * (1.0 - u * 0.08)
            if abs(dx) > hw:
                return False
            wv = math.sin(dx * 0.56 + 0.4) + 0.35 * math.cos(dx * 1.1)
            return wv > (u * 1.65 - 0.55)
        return abs(dx) <= hw

    lx, ly = -12.0, -44.0
    def lit(x: float, y: float, k: float) -> bool:
        return inside(lx + (x - lx) / k, ly + (y - ly) / k)

    def shade_wraith(x: float, y: float) -> Optional[Tuple[int, int, int]]:
        if not inside(x, y):
            return None
        t = (y + 54.0) / 51.0
        i = 5 if lit(x, y, 0.45) else (4 if lit(x, y, 0.76) else 3)
        fold = math.sin((x + t * 5.0 * -sway_dir) * 0.46)
        if t > 0.36 and fold < -0.30:
            i = max(1, i - 1)
        if t > 0.40 and fold > 0.55 and x < 7.0:
            i = min(5, i + 1)
        if not inside(x + 4.2, y + 3.2):
            i = 2
        if not inside(x + 2.0, y + 2.0) and x > 2.0:
            i = 1
        if (not inside(x - 2.6, y - 1.8)) and x < 2.0 and t < 0.84:
            i = 6
        fx = (x - 1.0) / 7.2
        fy = (y + 37.0) / 7.6
        if fx * fx + fy * fy <= 1.0:
            return VOID
        return C[i]

    g.shade(-27, -55, 27, -2, shade_wraith)

    # Dreadmaster gets a horned spectral crown atop the cowl!
    if variant == "dreadmaster":
        gold_hi = hex_rgb("#ffe478")
        gold_mid = hex_rgb("#d49628")
        gold_dk = hex_rgb("#6e3e12")
        for sx in (-1, 1):
            g.tube([(sx * 5, -49), (sx * 9, -54), (sx * 11, -57)], lambda u: 1.8 - u * 0.9, lambda u, d: gold_hi if u > 0.5 else gold_mid)
        g.tube([(-6, -48), (0, -50), (6, -48)], 1.6, lambda u, d: gold_hi if d < 0.4 else gold_dk)
        g.set(0, -51, EYE); g.set(0, -52, C[6])

    # Reaching spectral claws on both sides!
    g.tube([(-13, -29), (-20, -25), (-24, -27)], lambda u: 2.2 - u * 1.1, lambda u, d: C[2] if d > 0.6 else C[5])
    g.line(-24, -27, -27, -29, C[6]); g.line(-24, -26, -27, -25, C[5])
    g.tube([(12, -28), (19, -24), (23, -26)], lambda u: 2.0 - u * 1.0, lambda u, d: C[1] if d > 0.6 else C[4])
    g.line(23, -26, 26, -28, C[5]); g.line(23, -25, 26, -24, C[4])

    # Piercing slanted spectral eyes + hollow wailing mouth!
    for ex, ey in ((-2, -39), (-1, -38), (3, -38), (4, -39)):
        g.set(ex, ey, EYE)
        g.set(ex, ey - 1, C[6])
    g.ellipse(1.0, -33.2, 2.2, 2.6, lambda nx, ny: C[3] if nx * nx + ny * ny > 0.45 else C[1])

    g.outline_selout(lambda x, y, nx, ny: C[2] if nx + ny < -0.4 else C[0])
    return g.to_image_with_shadow(shadow_y_off=1, shadow_rx_frac=0.40)


def build_poison_ivy_native64() -> Image.Image:
    """
    Native 64x64 Asymmetrical Thorny Poison Ivy (contour-nudge leaves + woody coiled vines + glowing venom drops).
    """
    LEAF = [hex_rgb(h) for h in ("#0c1e16", "#163b28", "#1f5e36", "#2e8c44", "#54ba52", "#9be368", "#e2ffa6")]
    VINE = [hex_rgb(h) for h in ("#180e16", "#331e24", "#543230", "#7a4c3e", "#a36c52")]
    THORN = hex_rgb("#c42b3c")
    VENOM = hex_rgb("#c8ff66")

    g = PixelGrid64(-32, -56, 64, 64)

    # 1. Coiled asymmetrical woody stems + lashing tendrils
    stems = [
        [(-4, -8), (-12, -17), (-5, -28), (8, -33), (2, -44)],
        [(-5, -18), (-16, -24), (-23, -34)],
        [(3, -22), (16, -26), (22, -36)],
        [(-2, -12), (12, -12), (19, -18)],
    ]
    for s_idx, pts in enumerate(stems):
        rad0 = 3.8 if s_idx == 0 else 2.5
        g.tube(
            pts,
            lambda u, r0=rad0: r0 * (1.0 - 0.55 * u),
            lambda u, d: VINE[1] if d > 0.65 else (VINE[4] if d < 0.25 else VINE[3]),
        )

    # 2. 7 bold asymmetrical sharp-pointed serrated poison ivy leaves
    # (cx, cy, angle_deg, length, width)
    leaves = [
        (-13, -18, -148, 16.0, 7.6),
        (-15, -31, -122, 16.5, 7.8),
        (0,   -38,  -82, 18.0, 8.4),  # tall crown spear leaf
        (13,  -32,  -32, 16.5, 7.8),
        (15,  -19,   24, 15.5, 7.4),
        (-6,  -14,  140, 15.0, 7.2),
        (4,   -25,  -55, 14.5, 7.2),  # center focal leaf
    ]
    for lx0, ly0, ang_d, L, W in leaves:
        ang = math.radians(ang_d)
        ca, sa = math.cos(ang), math.sin(ang)
        def leaf_px(x: float, y: float, cx0=lx0, cy0=ly0, ca_=ca, sa_=sa, L_=L, W_=W) -> Optional[Tuple[int, int, int]]:
            rx, ry = x - cx0, y - cy0
            u = (rx * ca_ + ry * sa_) / L_
            v = (-rx * sa_ + ry * ca_) / W_
            if u < -0.15 or u > 1.05:
                return None
            t = max(0.0, min(1.0, (u + 0.15) / 1.20))
            env = (math.sin(t * math.pi) ** 0.65) * (1.0 - 0.28 * t) * (1.0 + 0.12 * math.sin(t * 14.0))
            if abs(v) > env:
                return None
            # Midrib vein + two lit/shaded leaf halves
            if abs(v) < 0.14 and u < 0.78:
                return LEAF[2]
            if v < 0:
                return LEAF[5] if u > 0.45 else LEAF[4]
            else:
                return LEAF[2] if abs(v) > env * 0.70 else LEAF[3]
        g.shade(lx0 - L - 2, ly0 - L - 2, lx0 + L + 2, ly0 + L + 2, leaf_px)

    # 3. Crimson thorns + glowing chartreuse venom drops on key tips
    for tx, ty, has_venom in ((-21, -34, True), (21, -35, True), (1, -51, True), (-18, -14, False), (17, -14, False), (-3, -27, False)):
        g.ellipse(tx, ty, 1.5, 1.5, THORN)
        if has_venom:
            g.ellipse(tx, ty - 2, 1.3, 1.3, VENOM)
            g.set(tx, ty - 3, LEAF[6])

    g.outline_selout(lambda x, y, nx, ny: LEAF[1] if nx + ny < -0.4 else LEAF[0])
    return g.to_image_with_shadow(shadow_y_off=1, shadow_rx_frac=0.44)


def build_worm_mass_native64(variant: str = "green") -> Image.Image:
    """Native 64x64 Crisp Coiled Worm Mass (contour-nudge segmented writhing cluster, zero blur!)."""
    if variant == "white":
        C = [hex_rgb(h) for h in ("#22202e", "#454259", "#726e87", "#a6a2b8", "#d6d3e0", "#f2f0f7", "#ffffff")]
    else:
        C = [hex_rgb(h) for h in ("#102112", "#22451e", "#3a732a", "#63ab38", "#9ad64c", "#cff27c", "#f2ffbd")]

    g = PixelGrid64(-32, -56, 64, 64)
    # 5 interlocking writhing worm coils (drawn back-to-front, each coil in 2 passes so dark border never overwrites core!)
    worms = [
        [(-14, -24), (-4, -34), (10, -32), (18, -22)],
        [(-18, -12), (-10, -22), (4, -24), (16, -16), (12, -8)],
        [(-16, -18), (-2, -16), (10, -18), (20, -10)],
        [(-10, -8),  (-2, -28), (8, -22),  (2, -10)],
        [(-20, -16), (-12, -10), (0, -8),  (14, -12)],
    ]
    for w_idx, pts in enumerate(worms):
        # Pass 1: dark border/under-body of this coil (separates overlapping coils cleanly!)
        g.tube(pts, lambda u: 4.1 * (0.76 + 0.24 * math.sin(u * math.pi)), lambda u, d: C[1])
        # Pass 2: bright segmented worm body on top (slightly offset top-left for 45-deg light!)
        pts_lit = [(x - 0.5, y - 0.6) for (x, y) in pts]
        def body_fn(u: float, d: float, wi=w_idx) -> Tuple[int, int, int]:
            seg = math.sin(u * 28.0 + wi * 1.7)
            if seg < -0.72:
                return C[2]  # crisp segment ring crease
            return C[4] if d > 0.55 else C[5]
        g.tube(pts_lit, lambda u: 2.9 * (0.76 + 0.24 * math.sin(u * math.pi)), body_fn)
        # Pass 3: wet dorsal specular highlight dots along the crest
        pts_hi = [(x - 1.1, y - 1.2) for (x, y) in pts]
        g.tube(
            pts_hi,
            lambda u: 1.2 * (0.76 + 0.24 * math.sin(u * math.pi)),
            lambda u, d, wi=w_idx: C[6] if math.sin(u * 28.0 + wi * 1.7) > 0.25 else None,
        )

    g.outline_selout(lambda x, y, nx, ny: C[1] if nx + ny < -0.4 else C[0])
    return g.to_image_with_shadow(shadow_y_off=1, shadow_rx_frac=0.45)


def harden_and_clean_swarm(img: Image.Image) -> Image.Image:
    """
    Cleans soft semi-alpha fringes off dense swarm sprites while preserving crisp
    pixel contact shadows underneath (reduces swarm blur_px to 0!).
    """
    im = img.convert("RGBA").copy()
    w, h = im.size
    px = im.load()
    fg = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    fpx = fg.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            # Preserve faint dark ground shadow pixels separately (let crisp shadow replace them)
            if a < 160 and max(r, g, b) <= 65:
                continue
            if a >= 115:
                if (r, g, b) in WESNOTH_TC_MAGENTA:
                    g = min(255, g + 2)
                fpx[x, y] = (r, g, b, 255)
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(out, w // 2, h - 7, 19, 6, alpha_core=110, alpha_rim=60)
    out.alpha_composite(fg, (0, 0))
    return out


# ---------------------------------------------------------------------------
# 3. Material references. Base equipment is published from mod_base_items.
# ---------------------------------------------------------------------------

CANONICAL_METAL_RAMPS: Dict[str, Tuple[Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int]]] = {
    # (dark_rgb, mid_rgb, bright_rgb, accent_rgb)
    # Iron is clearly darker forged charcoal-iron; Steel is bright cool silver-steel!
    "iron":       ((28, 32, 40),   (80, 88, 98),    (156, 164, 178), (144, 114, 62)),
    "steel":      ((48, 58, 74),   (144, 160, 184), (242, 248, 255), (194, 158, 82)),
    "dsteel":     ((54, 40, 28),   (142, 112, 84),  (234, 206, 168), (206, 150, 70)),
    "stralite":   ((28, 56, 86),   (98, 168, 224),  (222, 248, 255), (186, 222, 252)),
    "voratun":    ((72, 48, 14),   (198, 150, 46),  (255, 244, 164), (248, 212, 92)),
    "copper":     ((66, 36, 24),   (178, 108, 68),  (248, 198, 150), (214, 156, 96)),
    "gold":       ((78, 54, 14),   (212, 168, 52),  (255, 244, 174), (248, 216, 104)),
    # Sea-metal trident tiers
    "coral":      ((102, 42, 44),  (214, 104, 92),  (255, 194, 172), (112, 210, 196)),
    "bluesteel":  ((34, 58, 92),   (86, 144, 208),  (204, 236, 255), (190, 210, 236)),
    "deepsteel":  ((26, 44, 64),   (66, 108, 136),  (168, 214, 236), (132, 188, 184)),
    "orite":      ((32, 66, 62),   (76, 164, 150),  (192, 248, 234), (226, 196, 102)),
    "orichalcum": ((86, 48, 20),   (212, 132, 52),  (255, 228, 148), (112, 226, 218)),
}

CANONICAL_LEATHER_RAMPS: Dict[str, Tuple[Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int]]] = {
    # (dark_rgb, mid_rgb, bright_rgb, buckle_rgb)
    "rough":      ((56, 38, 24),   (132, 94, 58),   (196, 150, 102), (170, 138, 70)),
    "cured":      ((62, 32, 16),   (148, 82, 38),   (214, 138, 78),  (208, 164, 72)),
    "hardened":   ((32, 24, 22),   (82, 66, 58),    (142, 122, 108), (176, 184, 198)),
    "reinforced": ((36, 40, 50),   (98, 106, 122),  (180, 188, 204), (214, 178, 86)),
    "drakeskin":  ((18, 48, 28),   (52, 122, 66),   (126, 202, 116), (228, 188, 84)),
}

CANONICAL_CLOTH_RAMPS: Dict[str, Tuple[Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int]]] = {
    "linen":     ((76, 66, 52),   (174, 158, 130), (238, 228, 200)),
    "woollen":   ((34, 52, 36),   (86, 122, 84),   (158, 194, 148)),
    "cashmere":  ((64, 22, 36),   (152, 58, 84),   (224, 126, 152)),
    "silk":      ((26, 40, 82),   (68, 104, 184),  (154, 188, 246)),
    "elvensilk": ((24, 62, 78),   (74, 158, 188),  (176, 236, 248)),
}

CANONICAL_WOOD_RAMPS: Dict[str, Tuple[Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int]]] = {
    # (dark_rgb, mid_rgb, bright_rgb, crystal_orb_rgb)
    "elm":        ((52, 32, 18),   (128, 84, 46),   (192, 138, 84),  (128, 196, 244)),
    "ash":        ((54, 50, 44),   (138, 130, 116), (208, 200, 184), (112, 220, 176)),
    "yew":        ((64, 22, 14),   (150, 62, 34),   (218, 118, 72),  (248, 178, 72)),
    "elvenwood":  ((24, 56, 36),   (68, 142, 92),   (148, 218, 162), (134, 232, 255)),
    "dragonbone": ((72, 66, 54),   (176, 168, 144), (244, 238, 218), (246, 98, 118)),
}


def _ramp_lerp(d: Tuple[int, int, int], m: Tuple[int, int, int], h: Tuple[int, int, int], t: float) -> Tuple[int, int, int]:
    t = 0.0 if t < 0.0 else (1.0 if t > 1.0 else t)
    if t <= 0.5:
        u = t * 2.0
        return (clamp_u8(d[0] + (m[0] - d[0]) * u), clamp_u8(d[1] + (m[1] - d[1]) * u), clamp_u8(d[2] + (m[2] - d[2]) * u))
    u = (t - 0.5) * 2.0
    return (clamp_u8(m[0] + (h[0] - m[0]) * u), clamp_u8(m[1] + (h[1] - m[1]) * u), clamp_u8(m[2] + (h[2] - m[2]) * u))
