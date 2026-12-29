"""Render the PWA skin from geometry, type and deterministic noise.

The JSON describes only logical file names and sprite extents for the Lua UI.
No original image is read. Tiles for the optional boot map are aliases to
unchanged Open Art files. The plate coordinates follow engine.ui.Base's
numeric keypad and the draw calls in tome/class/uiset/Minimalist.lua.
"""
from functools import lru_cache
import io
import json
import math
from pathlib import Path
import random
import re

from PIL import Image, ImageDraw, ImageFont, PngImagePlugin

from media import ART

LAYOUT = Path(__file__).with_name('ui_layout.json')
PAPER = '#f3dfae'
GOLD = '#d7ab65'
BRONZE = '#826747'
ICE = '#82e4e2'
SLATE = '#374f63'
INK = '#0b1622'
PANEL = '#132231'
VOID = (0, 0, 0, 0)


def png(im):
    info = PngImagePlugin.PngInfo()
    info.add_text('Software', 'ToME4 PWA / procedural skin')
    out = io.BytesIO()
    im.save(out, 'PNG', pnginfo=info, compress_level=8)
    return out.getvalue()


def diamond(d, x, y, r, fill, outline=None):
    d.polygon([(x, y-r), (x+r, y), (x, y+r), (x-r, y)], fill, outline)


def plate(d, xy, bg=INK, edge=BRONZE, r=5):
    x, y, x1, y1 = xy
    d.rounded_rectangle(xy, r, bg, edge)
    if min(x1-x, y1-y) >= 10:
        d.rounded_rectangle((x+2, y+2, x1-2, y1-2), max(1, r-2), outline=SLATE)
        for u, v in [(x+3, y+3), (x1-3, y1-3)]:
            diamond(d, u, v, 1, GOLD)


def sky(variant):
    """A dusk sky, lit citadel, mountain silhouettes and a rippling fjord."""
    rng = random.Random(667 + variant)
    w, h = 960, 540
    im = Image.new('RGB', (w, h))
    d = ImageDraw.Draw(im)
    glow = [(250, 171, 99), (91, 178, 184), (212, 121, 117)][variant]
    sun = [(740, 185), (215, 161), (724, 179)][variant]
    def mix(a, b, f):
        f = min(1.0, max(0.0, f))
        return tuple(round(x*(1-f)+y*f) for x, y in zip(a, b))
    for y in range(321):
        t = (y/320)**1.25
        d.line((0, y, w, y), mix((8, 18, 36), glow, t))
    for i in range(260):
        u, v = rng.randrange(w), rng.randrange(195)
        c = mix(im.getpixel((u, v)), (213, 239, 247), rng.random()**2)
        d.point((u, v), c)
        if i % 29 == 0:
            d.line((u-1, v, u+1, v), c)
            d.line((u, v-2, u, v+2), c)
    sx, sy = sun
    for radius in range(100, 40, -1):
        c = mix(glow, (251, 217, 160), (100-radius)/60)
        for v in range(sy-radius, sy+radius+1):
            u = round(math.sqrt(max(0, radius*radius-(v-sy)**2)))
            col = mix(im.getpixel((sx, v)), c, (101-radius)/680)
            d.line((sx-u, v, sx+u, v), col)
    d.ellipse((sx-47, sy-47, sx+47, sy+47), '#ffe6b1')
    for _ in range(75):
        x, y = rng.randrange(w), rng.randrange(110, 270)
        width = rng.randint(12, 132)
        c = mix(im.getpixel((x, y)), glow, .29)
        for a in range(5):
            z = x+rng.randrange(width)
            d.line((z-15, y+a, z+width//3, y+a), c)
    for u, v in [(52, -65), (64, -73), (68, -61), (37, -68), (72, -82)]:
        d.line((sx+u-3, sy+v-1, sx+u, sy+v+1, sx+u+3, sy+v-2), INK)
    for layer, c in enumerate(['#745571', '#4d4860', '#2e384e', '#182b40']):
        last = -30
        y = 258
        while last < w:
            x = last+rng.randint(36, 123)
            top = rng.randint(98, 210)+layer*31
            summit = last + (x-last)*.5
            valley = rng.randint(250, 295) + layer*7
            d.polygon([(last, y), (summit, top), (x, valley), (x, 321), (last, 321)], c)
            if layer < 2:
                d.polygon([(summit, top), (summit+11, top+31), (summit+3, top+19),
                           (summit, top+24), (summit-4, top+15), (summit-11, top+25)],
                          '#bc9192' if not layer else '#816d83')
            last, y = x, valley
    # Asymmetry keeps the middle clear for the engine's live menu.
    tower = 175 if sx > w//2 else 791
    d.polygon([(tower-205, 321), (tower-157, 253), (tower-53, 223),
               (tower+30, 230), (tower+84, 264), (tower+181, 321)], '#102234')
    for off, level, width in [(-91, 192, 12), (-75, 211, 13), (-33, 166, 22),
                              (-9, 108, 23), (9, 157, 18), (37, 202, 10), (53, 212, 14)]:
        x = tower + off
        d.rectangle((x-width//2, level, x+width//2, 243), '#0d1b2c')
        d.rectangle((x-width//2-2, level, x+width//2+2, level+4), '#15283f')
        d.polygon([(x-width//2-2, level), (x, level-width*2), (x+width//2+2, level)], '#0e1d32')
        d.line((x, level-width*2-7, x, level), '#0e1d32')
        d.line((x+width//2, level+4, x+width//2, 226), '#9c695b')
        for v in range(level+10, 226, 13):
            for u in range(x-width//2+3, x+width//2, 5):
                if rng.random() < .35:
                    d.line((u, v, u, v+3), '#ffce77')
    d.rectangle((tower-63, 222, tower+37, 245), '#0d1b2c')
    for y in range(320, h):
        d.line((0, y, w, y), mix((63, 84, 104), (5, 18, 31), (y-320)/132))
    for _ in range(1600):
        x = rng.randint(0, w-1)
        y = rng.randint(321, 450)
        f = 1-abs(sx-x)/(25+(y-320)*.6)
        col = mix(im.getpixel((x, y)), glow if f > 0 else (109, 136, 155), rng.uniform(.05, .5)*max(.17, f))
        d.line((x, y, x+rng.randint(1, 17), y), col)
    for layer, c in enumerate(['#11283b', '#0e2030', '#091522', '#060f19']):
        for x in range(0, w, 3):
            v = 359+layer*53+math.sin(x/85+layer)*13 - 170*(abs(x-w/2)/(w/2))**3
            d.rectangle((x, v, x+3, h), c)
            if rng.random() < .2 and (x < 285 or x > 676):
                size = rng.randint(5, 26+layer*8) * (1.9 if x < 72 or x > w-90 else 1)
                d.line((x, v+3, x, v-size), c, 2)
                for a in range(1, 6):
                    u = a*size/27
                    z = v-size + a*size/6
                    d.polygon([(x-u, z), (x, z-size*.27), (x+u, z)], c)
    return im.resize((1920, 1080), Image.Resampling.NEAREST)


def slice_panel(d, path, stem, number, w, h):
    col, row = (number-1)%3, 2-(number-1)//3
    edge, fill = SLATE, PANEL
    big = 'dialogframe' in stem
    inset = 0
    if big:
        edge, fill = GOLD, (12, 23, 35, 251)
        if '/quest' in path or '/deathbox' in path:
            inset = 53
        elif '/chat-ui' in path:
            inset = 4
        elif '/parchment-ui' in path or '/achievement-ui' in path:
            inset = 10
        elif w == 64 or h == 64:
            inset = 32
    elif 'selector' in stem:
        edge, fill = '#65859a', (46, 82, 107, 214)
        if 'sel' in stem[8:]:
            edge, fill = '#f6cf8d', (83, 93, 119, 232)
        if 'green' in stem:
            edge, fill = '#7cdfbf', (33, 98, 95, 226)
    elif 'sel' in stem:
        edge, fill = GOLD, '#304e60'
    elif 'textbox' in stem:
        edge, fill = '#5b7c8a', '#07121c'
    elif 'hotkey' in stem:
        # The engine places all eight outer strips outside the toolbar.
        # The large dark skin UVs must stay clear of the combat log.
        inset = 61 if w == h == 64 else 0
        edge, fill = BRONZE, (8, 19, 30, 197)
    elif 'heading' in stem or 'button' in stem:
        edge, fill = '#6f8c9a', '#203649'
    elif '/icon-frame/' in path:
        edge, fill = GOLD, VOID
    elif '/tooltip/' in path:
        edge, fill = '#997952', '#0b1720'
    elif 'border' in stem:
        edge, fill = GOLD, VOID
    x0 = min(w-1, inset) if col == 0 else 0
    x1 = max(0, w-1-inset) if col == 2 else w-1
    y0 = min(h-1, inset) if row == 0 else 0
    y1 = max(0, h-1-inset) if row == 2 else h-1
    if big and row == 0 and h > 100:
        y0 = h-27
    if 'title_dialog' in stem:
        y0 = 18
    d.rectangle((x0, y0, x1, y1), fill)
    if col != 1:
        x = x0 if col == 0 else x1
        d.line((x, y0, x, y1), edge)
    if row != 1:
        y = y0 if row == 0 else y1
        d.line((x0, y, x1, y), edge)
    if big and min(w, h) >= 32:
        a, b = 1-col, 1-row
        if a:
            d.line((x+a*3, y0, x+a*3, y1), SLATE)
        if b:
            d.line((x0, y+b*3, x1, y+b*3), SLATE)
        if a and b:
            d.line((x+a*12, y, x, y+b*12), edge)
            diamond(d, x+a*3, y+b*3, 4, INK, GOLD)
            diamond(d, x+a*3, y+b*3, 1, ICE)


def resource(d, s, w, h):
    if s == 'fill':
        for y in range(h):
            val = round(142 + 105*(1-y/h))
            d.line((0, y, w, y), (val, val, val))
    elif s == 'back':
        plate(d, (12, 4, 202, 36), bg='#0a1222', edge=SLATE)
    elif s.startswith('front'):
        kind = s.removeprefix('front_').removesuffix('_dark')
        shade = {'life':'#f56a61', 'life_armored':'#9ef0ff', 'mana':'#81afff', 'stamina':'#ffd367',
                 'hate':'#d172e5', 'psi':'#bb86e4', 'nature':'#8cda8e', 'negative':'#9ba5cf',
                 'paradox':'#da86fa', 'positive':'#fff795', 'vim':'#d8628d'}.get(kind, ICE)
        d.rectangle((47, 8, 195, 32), outline='#53718a' if s.endswith('dark') else BRONZE)
        d.line((49, 10, 193, 10), (251, 255, 247, 79))
        for x in (85, 121, 158):
            d.line((x, 10, x, 12), '#e6d7b0')
        diamond(d, 30, 20, 17, INK, BRONZE)
        if kind.startswith('life'):
            d.ellipse((22, 13, 30, 21), shade)
            d.ellipse((30, 13, 38, 21), shade)
            d.polygon([(22, 18), (38, 18), (30, 28)], shade)
        elif kind == 'stamina':
            d.polygon([(31, 10), (23, 21), (29, 21), (27, 30), (37, 17), (31, 17)], shade)
        else:
            diamond(d, 30, 20, 9, shade)
            diamond(d, 30, 20, 5, INK)
            diamond(d, 30, 20, 2, shade)
    elif s.startswith('hourglass'):
        if s == 'hourglass_front':
            d.line([(11, 8), (51, 8), (12, 86), (51, 86), (11, 8)], GOLD, 3)
        elif 'shadow' not in s:
            d.polygon([(2, 1), (w-2, 1), (w//2, h-2)], '#c08d47')
    elif s.startswith('ammo') and 'shadow' not in s:
        plate(d, (3, 3, w-4, h-4))
        d.line((10, h-13, 27, 12), PAPER, 2)
        d.polygon([(28, 11), (27, 21), (19, 15)], GOLD)


def overland(path, art):
    """Map the boot demo and inventory filters to redistributable tile entries."""
    leaf = path.split('/gfx/', 1)[-1]
    if '/inven_tabs/' in leaf:
        leaf = 'dark-ui/inven_tabs/' + path.rsplit('/', 1)[1]
    elif '/boot/' not in path and not leaf.startswith(('particles_images/', 'tactical_', 'objstack')):
        return
    key = ART + leaf
    if key in art:
        return art[key]
    if leaf.startswith('terrain/trees/'):
        if 'shadow' in leaf or 'trunk' in leaf:
            return
        key = 'tall_pine_summer' if 'pine' in leaf else 'tall_oak_summer'
        return art.get(ART + 'terrain/trees/' + key + '.png')
    if leaf.startswith('terrain/grass/'):
        return art[ART + 'terrain/grass.png']
    if leaf.startswith('terrain/'):
        return art[ART + 'terrain/' + ('granite_wall1.png' if 'wall' in leaf else 'floor_tile.png')]
    if leaf.startswith('player/'):
        name = next((s for s in ['dwarf', 'halfling'] if s in leaf), 'cornac')
        return art[ART + 'player/' + name + '_male.png']
    if leaf.startswith('npc/'):
        return art[ART + 'npc/' + ('armored_skeleton_warrior.png' if 'skeleton' in leaf
                                    else 'giant_troll_prox_the_mighty.png')]


def hud(d, s, group, w, h, label):
    x, y = w//2, h//2
    if 'shadow' in s:
        return
    if group == 'resources':
        resource(d, s, w, h)
    elif group == 'playerframe':
        if s == 'back':
            delta = 5 if w > 350 else 0
            plate(d, (7, 6+delta, min(w-1, 336), 100+delta), (10, 21, 32, 232), BRONZE, 13)
            plate(d, (15+delta, 13, 71+delta, 69), '#1d3645', GOLD)
            d.line((80, 36+delta, 325, 36+delta), SLATE)
            d.ellipse((81, 48+delta, 92, 59+delta), BRONZE, GOLD)
            d.line((86, 50+delta, 86, 57+delta), PAPER, 2)
            off = delta * 2
            d.rectangle((116+off, 84+delta, 249+off, 93+delta), '#040b12', SLATE)
        elif s == 'exp':
            d.rectangle((0, 0, w, h), '#49b9b8')
        elif s == 'exp_levelup':
            d.rounded_rectangle((8, 9, w-8, h-9), 4, outline=GOLD, width=2)
        elif s in ('attack', 'defend'):
            y = 18
            diamond(d, x, y, 14, INK, BRONZE)
            if s == 'attack':
                d.line((x-7, y+7, x+6, y-6), PAPER, 3)
                d.line((x-8, y, x, y+8), GOLD, 2)
            else:
                d.polygon([(x-7, y-6), (x+7, y-6), (x+6, y+3), (x, y+9), (x-6, y+3)], ICE)
        elif s == 'levelup':
            diamond(d, x, y, min(w, h)//2-1, GOLD, PAPER)
            d.line((x, y-5, x, y+5), INK, 3)
            d.line((x-5, y, x+5, y), INK, 3)
        else:
            label('!' if s == 'encumber' else '$', 22, GOLD)
    elif group == 'minimap':
        if s == 'back':
            ox, oy = (60, 36) if w == 242 else (50, 30)
            plate(d, (ox-9, oy-9, ox+158, oy+158), (10, 19, 28, 214), GOLD, 7)
        elif s == 'compass':
            d.ellipse((1, 1, w-2, h-2), INK, BRONZE)
            d.polygon([(x, 4), (x-5, y+6), (x, y+3), (x+5, y+6)], PAPER)
            d.polygon([(x, h-4), (x-3, y+6), (x+3, y+6)], '#ee7056')
        elif s == 'transp':
            d.rectangle((0, 0, w-1, h-1), outline=SLATE)
    elif s in ('mainmenu', 'inventory', 'talents', 'lore', 'quest', 'padlock_open', 'padlock_closed'):
        c = PAPER
        if s == 'mainmenu':
            for i in (14, 23, 32):
                d.line((19, i, 45, i), c, 3)
        elif s == 'inventory':
            d.arc((25, 8, 39, 22), 180, 360, c, 2)
            d.rounded_rectangle((18, 15, 46, 36), 4, outline=c, width=2)
            d.line((19, 24, 45, 24), c, 2)
            diamond(d, 32, 24, 4, GOLD)
        elif s == 'talents':
            for angle in range(0, 180, 45):
                dx, dy = math.cos(math.radians(angle))*15, math.sin(math.radians(angle))*15
                d.line((32-dx, 24-dy, 32+dx, 24+dy), c, 2)
            diamond(d, 32, 24, 9, ICE, c)
        elif s == 'lore':
            for j in [18, 32]:
                d.rectangle((j, 13, j+14, 35), outline=c, width=2)
                d.line((j+4, 19, j+11, 19), GOLD)
                d.line((j+4, 24, j+11, 24), GOLD)
        elif s == 'quest':
            label('!', 27, GOLD)
            diamond(d, 32, 24, 19, None, GOLD)
        else:
            start = 18 if s.endswith('open') else 24
            d.rounded_rectangle((start, 10, start+16, 29), 7, outline=c, width=2)
            d.rectangle((21, 20, 43, 36), GOLD, PAPER)
            d.line((32, 25, 32, 31), INK, 3)
    elif s == 'icons_bg':
        plate(d, (6, 1, w-7, h-2), (11, 24, 34, 215), SLATE, 6)
    elif s.startswith('party-portrait') or s.startswith('itemframe'):
        d.rectangle((0, 0, w-1, h-1), outline=SLATE if 'unselect' in s else GOLD, width=2)
        if s.endswith('-lev'):
            diamond(d, w-6, 6, 5, ICE)
    elif s == 'move_handle':
        for x1 in (-6, 0, 6):
            for y1 in (-6, 0, 6):
                diamond(d, x+x1, y+y1, 2, PAPER)
    else:
        plate(d, (0, 0, w-1, h-1), (9, 19, 31, 220), SLATE)


def paint(path, w, h, font):
    g, _, s = path.split('/gfx/')[-1].rpartition('/')
    group = g.split('/')[-1]
    s = s.removesuffix('.png')
    im = Image.new('RGBA', (w, h), VOID)
    d = ImageDraw.Draw(im)
    x, y = w//2, h//2
    rng = random.Random(path)
    def label(text, px, color=PAPER, pos=None):
        d.text(pos or (x, y), text, font=font(px), fill=color, anchor='mm',
               stroke_width=1 if px > 20 else 0, stroke_fill=INK)
    frame = re.fullmatch(r'((?:\w+_)?dialogframe_|button(?:_sel)?|heading(?:-sel)?|selector(?:-green|-sel)?|'
                         r'textbox(?:-sel)?|hotkey_|frame|border_|)([1-9])(?:_left|_right|_middle)?', s)
    if (s in ('invis', 'empty-ui', 'dialogframe_backglow', 'targetshader') or
            group == 'invisible-ui' or 'shadow' in s or 'trunk' in s):
        return im
    if frame:
        slice_panel(d, path, s, int(frame[2]), w, h)
    elif group == 'background':
        if s in ('tome', 'tome2', 'tome3'):
            return sky(('tome', 'tome2', 'tome3').index(s))
        if s == 'tome-logo':
            label("Tales of Maj'Eyal", 67, PAPER, (x, y-26))
            d.line((122, y+30, w-122, y+30), GOLD, 2)
            diamond(d, x, y+30, 7, INK, GOLD)
            label('O P E N   A R T', 22, GOLD, (x, y+60))
        else:
            label('Netcore Games', 19)
    elif group in ('resources', 'hotkeys', 'playerframe', 'minimap', 'minimalist') or s.startswith(('move_handle','padlock_', 'party-portrait', 'itemframe')):
        hud(d, s, group, w, h, label)
    elif s.startswith('checkbox'):
        plate(d, (1, 1, w-2, h-2))
        if s.endswith('-ok'):
            d.line([(5,y), (x-2, h-7), (w-6, 6)], ICE, 3)
    elif s in ('plus','minus'):
        d.line((2, y, w-3, y), GOLD, 3)
        if s == 'plus':
            d.line((x, 2, x, h-3), GOLD, 3)
    elif s.startswith('bar_title_'):
        n = 7 if s.endswith('left') else 9 if s.endswith('right') else 8
        slice_panel(d, path, 'title_dialog', n, w, h)
    elif s.startswith('scrollbar'):
        if s == 'scrollbar':
            d.line((x, 0, x, h), SLATE, 3)
        elif s.endswith('sel'):
            diamond(d, x, y, min(x, y)-2, GOLD, PAPER)
        else:
            delta = 5 if 'top' in s else -5
            d.polygon([(x-5, y+delta), (x, y-delta), (x+5, y+delta)], GOLD)
    elif s in ('cursor', 'textbox-cursor'):
        d.rectangle((0, 0, 1, h), ICE)
    elif s.startswith(('separator','border_')):
        if 'vert' in s or s in ('separator-top', 'separator-bottom'):
            d.line((x, 0, x, h), BRONZE)
        else:
            d.line((0, y, w, y), BRONZE)
        if not s.endswith(('middle','hori','vert')):
            diamond(d, x, y, min(5,x,y), GOLD)
    elif group == 'waiter':
        if s == 'loading':
            d.arc((2, 2, w-3, h-3), 0, 279, ICE, 3)
        elif s == 'bar':
            d.rectangle((0, y-3, w, y+3), ICE)
        else:
            d.rectangle((0, y-4, w, y+4), INK, SLATE)
            if s != 'middle':
                diamond(d, x, y, 10, GOLD, PAPER)
    elif s.startswith('talent_frame_'):
        color = {'sustain':GOLD, 'disabled':SLATE, 'ok':'#5e9c9c', 'cooldown':'#ad5551'}[s[13:]]
        d.rounded_rectangle((1,1,w-2,h-2), 5, outline=color, width=3)
    elif s.startswith('mouse'):
        d.polygon([(2,2), (6,32), (12,24), (19,37), (23,35), (17,21), (28,20)], ICE if '-' in s else PAPER, INK)
    elif s.startswith('target_'):
        if s == 'target_cursor':
            d.ellipse((1,1,w-2,h-2), outline=ICE, width=2)
            for a in (0, 90, 180, 270):
                u, v = math.cos(math.radians(a)), math.sin(math.radians(a))
                d.line((x+u*8, y+v*8, x+u*x, y+v*y), PAPER, 2)
        else:
            d.polygon([(3, y-4), (44, y-4), (44, 18), (62, y), (44, 46), (44, y+4), (3, y+4)], ICE)
    elif s.startswith('tactical_'):
        color = '#e45c47' if 'enemy' in s else ICE
        d.rectangle((0, 0, w-1, h-1), outline=color, width=2)
    elif s.startswith('objstack'):
        label(s[-1] if s[-1].isdigit() else '+', min(15, h-1))
    elif group == 'weather' or s.startswith(('particle', 'spikes_', 'flame_')) or s == 'beam':
        alpha = 52 if group == 'weather' else 245
        rgb = (102, 117, 133) if s.startswith('dark') else (230, 190, 119) if 'sand' in s else (235, 244, 255)
        if 'torus' in s:
            d.ellipse((1,1,w-2,h-2), outline='white', width=3)
        else:
            radius = min(x, y)
            for r in range(radius, 0, -1):
                d.ellipse((x-r, y-r, x+r-1, y+r-1), rgb + (round(alpha*(1-r/(radius+1))**2),))
    elif group == 'equipdoll':
        letters = {'ammo':'矢','amulet':'链','belt':'带','body':'甲','boots':'靴','cloak':'披',
                   'gem':'石','hands':'手','head':'盔','light':'灯','mainhand':'主','offhand':'副',
                   'psionic':'念','ring':'戒','tool':'具'}
        label(letters.get(s.split('_')[0], '·'), 17, '#647685')
    elif s.startswith('portrait_frame'):
        plate(d, (0,0,w-1,h-1), VOID if s.endswith('front') else INK)
    elif s.startswith('chat_ui_deco'):
        edge = 2 if 'left' in s else w-3
        d.line((edge, 0, edge, h), BRONZE)
    elif group == 'loadtiles':
        d.ellipse((5, 5, w-6, h-6), INK, GOLD, 3)
        for offset in range(8):
            u, v = math.cos(offset*math.pi/4), math.sin(offset*math.pi/4)
            diamond(d, round(x+u*x*.64), round(y+v*y*.64), 4, GOLD)
        diamond(d, x, y, 14, ICE)
    elif s.endswith('-icon') or s in ('te4-icon','icon-select','trophy_gold'):
        diamond(d, x, y, x-1, INK, GOLD)
        label(s[0].upper(), min(19, h//2), PAPER)
    elif s in ('discord', 'facebook', 'forums', 'twitter', 'paypal', 'patreon') or group == 'dlcs-icons':
        label(s.replace('-banner','').replace('no-', '').title(), min(22, h//2))
    elif group == 'deathbox-ui':
        diamond(d, x, y, x-16, INK, GOLD)
        label('✦', 44)
    elif group == 'attacks':
        d.arc((3, 3, w-4, h-4), rng.randrange(190), 312, PAPER, 4)
    else:
        plate(d, (0, 0, w-1, h-1), (12, 23, 35, 223), SLATE)
    return im


def layout():
    tables = json.loads(LAYOUT.read_bytes())
    for parent, groups in tables.items():
        if not parent.startswith(('game/engines/default/', 'game/modules/tome/')) or '/gfx' not in parent:
            raise ValueError('Unexpected UI destination')
        for size, stems in groups.items():
            w, h = [int(n) for n in size.split('x')]
            if not (0 < w <= 1920 and 0 < h <= 1080):
                raise ValueError('Invalid UI size')
            for stem in stems.split():
                name = parent + '/' + stem + '.png'
                if '..' in name or not re.fullmatch(r'[\w/.-]+', name):
                    raise ValueError('Invalid UI path')
                yield name, w, h


def render(typeface, art):
    @lru_cache(maxsize=24)
    def font(size):
        return ImageFont.truetype(io.BytesIO(typeface), size, layout_engine=ImageFont.Layout.BASIC)
    for name, w, h in layout():
        tile = overland(name, art)
        yield name, tile if tile is not None else png(paint(name, w, h, font))
