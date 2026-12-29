"""Batch 1B. Run with Python 3 and Pillow. Coordinates are in final pixels unless marked grid."""
from io import BytesIO
from PIL import ImageChops
import math
from collections import Counter
from functools import lru_cache
from pathlib import Path
from typing import Tuple

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent
RAW_DIR = ROOT / "raw"

QA = ROOT.parents[1] / "qa" / "qa_boss_batch1b.png"

TC_MAGENTA = {
    tuple(bytes.fromhex(v))
    for v in (
        "3f0016 55002a 690039 7b0045 8c0051 9e005d b10069 c30074 d6007f "
        "ec008c ee3d96 ef5ba1 f172ac f287b6 f49ac1 f6adcd f8c1d9 fad5e5 fde9f1"
    ).split()
}

@lru_cache(maxsize=None)
def rgb_to_oklab(rgb: Tuple[int, int, int]) -> Tuple[float, float, float]:
    r, g, b = [((v / 255.0 + 0.055) / 1.055) ** 2.4 if v > 10 else v / 3294.6 for v in rgb]
    l_ = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ** (1.0 / 3.0)
    m_ = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ** (1.0 / 3.0)
    s_ = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ** (1.0 / 3.0)
    L = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
    a = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
    b_ = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
    return (L, a, b_)

def grid(raw):
    if raw.size != (1024,1024): raise RuntimeError("Sheet dimensions")

    def costs(axis):
        # Minimize local edge energy on both sides of the sample center.
        delta = ImageChops.difference(axis, ImageChops.offset(axis, 1, 0)).tobytes()
        e = [sum(delta[i::4]) for i in range(4)]
        return [e[i] + e[(i+1)%4] for i in range(4)]

    gray = raw.convert("L")
    ex, ey = costs(gray), costs(gray.transpose(Image.Transpose.TRANSPOSE))
    _, ox, oy = min((ex[x]+ey[y], x, y) for x in range(4) for y in range(4))
    return grid_slice(raw, ox, oy)

def grid_slice(raw,ox,oy):
    result = Image.new("RGB", (256, 256))
    p = raw.load()
    result.putdata([p[4*x+ox, 4*y+oy] for y in range(256) for x in range(256)])
    return result

def sprite(pixels):
    im = Image.new("RGBA", (64, 64))
    for pos, color in pixels.items():
        im.putpixel(pos, color + (255,))
    return im

def audit(im):
    if im.mode!="RGBA" or im.size!=(64,64): raise RuntimeError("Format")
    px = {(x,y):im.getpixel((x,y)) for x in range(64) for y in range(64)
          if im.getpixel((x,y))[3]}
    semi = sum(c[3]!=255 for c in px.values())
    tc = sum(c[:3] in TC_MAGENTA for c in px.values())
    if not px or len(px)>=4096 or semi or tc or len(TC_MAGENTA)!=19: raise RuntimeError("Alpha or TC")
    isolated = same = edges = 0
    for (x,y),c in px.items():
        if not any((x+dx,y+dy) in px for dx,dy in AROUND):
            raise RuntimeError(f"Isolated foreground at {x,y}")
        isolated += all(px.get((x+i,y+j))!=c for i in (-1,0,1)
                        for j in (-1,0,1) if i or j)
        for pt in ((x+1,y),(x,y+1)):
            if pt in px:
                edges += 1
                same += px[pt]==c
    return len(set(px.values())),semi,isolated,100*same/edges,tc

def board(results,metrics):
    out=Image.new("RGB",(1200,108+280*8+224),"#101622")
    d=ImageDraw.Draw(out)
    def label(x,y,s,size=15,color="#ecf1fa",anchor="lm"):
        font=ImageFont.truetype("DejaVuSans.ttf",size)
        l,t,r,b=d.textbbox((x,y),s,font=font,anchor=anchor)
        if not (0<=l<r<out.width-12 and 0<=t<b<out.height): raise RuntimeError(s)
        d.text((x,y),s,font=font,fill=color,anchor=anchor)
    label(24,32,"OPEN ART   /   BOSS ARTIFACTS     +     BATCH 1B     ·     64 PX",23)
    label(1168,32,"8 / 8 TECH CHECKS PASSED",16,"#8ae5c9","rm")
    centers=(54,148,242,424,605,688,772,862)
    for x,s in zip(centers,("Raw 64","Base 64","Final 64","Nearest 4×","Floor 32","Grass 32","White 64","Black 64")):
        label(x,81,s,14,"#95cce4","mm")
    label(936,81,"Pixel audit   /   opaque pixels",15,"#95cce4")
    nearest=Image.Resampling.NEAREST
    art=ROOT.parents[3]/"game/modules/tome/data/gfx/open_art"
    terrain=[Image.open(art/"terrain"/(n+".png")).convert("RGB")
           for n in ("floor_tile","grass")]
    tiles=[tile.resize((32,32),Image.Resampling.LANCZOS) for tile in terrain]
    bases={}
    for i,(name,(raw,im)) in enumerate(results.items()):
        y=248+i*280
        d.rectangle((0,y-140,1199,y+138),("#202839","#192132")[i%2])
        label(22,y-99,f"{i+1:02}    {name}",14)
        base=Image.open(art/"object"/(REFERENCES[i]+".png")).convert("RGBA")
        bases[REFERENCES[i]]=base
        label(148,y+65,REFERENCES[i],13,"#9badc8","mm")
        for x,icon,size,bg in zip(centers,(raw,base,im,im,im,im,im,im),
                (64,64,64,256,32,32,64,64),["#49526a"]*4+tiles+["white","black"]):
            tile=bg.copy() if isinstance(bg,Image.Image) else Image.new("RGB",(size,size),bg)
            resamp = Image.Resampling.LANCZOS if size == 32 else nearest
            icon=icon.convert("RGBA").resize((size,size),resamp)
            tile.paste(icon,mask=icon.getchannel("A"))
            out.paste(tile,(x-size//2,y-size//2))
        values,note=metrics[name]
        for j,(key,val) in enumerate(zip(("RGB colors","Partial alpha","Solo color (8-way)","Same RGB (4-way)","Wesnoth TC"),values)):
            yy=y-87+j*33
            label(936,yy,key,14)
            label(1168,yy,f"{val:.1f}%" if j==3 else str(val),15,"#8ae5c9","rm")
        label(936,y+95,note,14,"#8ae5c9")
    y=2348
    label(22,y+24,"WEAPON SILHOUETTES    /    FLOOR",17,"#95cce4")
    label(1168,y+24,"64 PX    +    32 PX",14,"#8ae5c9","rm")
    bases["blade_of_distorted_time"]=Image.open(ROOT.parent/"approved"/"blade_of_distorted_time.png").convert("RGBA")
    bases["2hsword_crystalline"]=Image.open(ROOT.parent/"approved"/"2hsword_crystalline.png").convert("RGBA")
    names=("axe_iron","axe_malediction","axe_skullcleaver","battleaxe_the_gaping_maw",
           "sword_iron","blade_of_distorted_time","wintertide","2hsword_crystalline","whip_cured","whip_of_urh_rok")
    for j,name in enumerate(names):
        x=69+118*j
        icon=bases[name] if name in bases else results[name][1]
        d.rectangle((x-58,y+46,x+58,y+209),("#202839","#192132","#252339")[0 if j<4 else 1 if j<8 else 2])
        for size,dy in ((64,57),(32,130)):
            tile=terrain[0].resize((size,size),Image.Resampling.LANCZOS)
            fg=icon.resize(tile.size,Image.Resampling.LANCZOS)
            tile.paste(fg,mask=fg.getchannel("A"))
            out.paste(tile,(x-size//2,y+dy))
        title=name.replace("2hsword_crystalline","2H Sword|Crystalline").replace("_"," ").title().replace("Battleaxe The Gaping Maw","Battleaxe / The|Gaping Maw").replace("Blade Of Distorted Time","Blade of|Distorted Time")
        for k,line in enumerate(title.split("|")):
            label(x,y+178+16*k,line,12,anchor="mm")
    return out


NAMES = "axe_malediction axe_skullcleaver battleaxe_the_gaping_maw wintertide helm_of_garkul molten_skin staff_broken_top_telos whip_of_urh_rok".split()
REFERENCES = "axe_iron axe_iron 2haxe_iron sword_iron helm_steel leather_rough staff_elm whip_cured".split()
# Source sheet, quadrant, occupied grid rectangle, target width and height.
SOURCES = [
    ("sheet1_weapons_v2",0,(18,22,113,109),(51,47)),
    ("sheet1_weapons_v2",1,(17,27,111,109),(51,45)),
    ("sheet1_weapons",2,(19,14,118,108),(58,55)),
    ("sheet3_wintertide_whip",0,(19,19,109,109),(52,52)),
    ("sheet2_relics",0,(32,25,100,110),(43,54)),
    ("sheet2_relics",1,(18,27,110,110),(55,50)),
    ("sheet2_relics",2,(21,17,109,107),(53,54)),
    ("sheet3_wintertide_whip",2,(19,19,108,109),(54,55)),
]
RAMPS = {
    0:"20191f 39272a 584037 896447 bd986b 32302a 494932 797f42 9eaf50 c3dd65 e5fa95 f6ffbc",
    1:"271521 492927 78483a a47856 cca77a eed4a1 fff7db 540e20 811324 ac1e29 d83634 ff6c54 ffb890",
    2:"191820 35303a 56505a 897974 453025 795339 404832 303331 515650 7b8279 a9b1a4 dce6d7 0e2a19 34823e 84da53 d6ff91",
    4:"101825 25303c 3c4b57 536572 6e8089 909fa3 b3c0bd d7dfd6 f7fff3 080e17",
    5:"221821 44262a 633831 895548 b07c60 d0aa80 e9cea0 fff1c3 382d32 5d4945 866c5c ad9680 cbb49a a92119 f45023 ffb642",
    6:"201732 432e56 66438b 875bbe b98eff e8d8ff ffffff 362330 603836 895444 b57855 e6b480 86729c c1afce",
    3:"172439 294366 416e92 659cc2 88ccea b3ecff ecffff 266296 279bdb 52eaff ffffff d6f8ff 92bcd4 527598",
    7:"151421 3e3542 806870 e9b77c 711420 d52a12 ff7119 ffc339 fff9cf",
}
PAL = {i:[tuple(bytes.fromhex(c)) for c in ramp.split()] for i,ramp in RAMPS.items()}
DIRS=((1,0),(-1,0),(0,1),(0,-1))
AROUND=DIRS+((1,1),(-1,-1),(-1,1),(1,-1))

def pixels(im):
    return im.get_flattened_data() if hasattr(im,"get_flattened_data") else im.getdata()

def sample(sheet,i):
    _,quad,rect,size=SOURCES[i]
    left,top=128*(quad%2),128*(quad//2)
    q=sheet.crop((left,top,left+128,top+128)).crop(rect)
    mask=Image.new("L",q.size)
    mask.putdata([255*(min(c)<218 or max(c)-min(c)>17 or min(c)>246 or c[2]>250)
                  for c in pixels(q)])
    q.putalpha(mask)
    q=q.resize((q.width*8,q.height*8),Image.Resampling.NEAREST).resize(size,Image.Resampling.BOX)
    return {(j%q.width+(64-q.width)//2,j//q.width+(64-q.height)//2):c[:3]
            for j,c in enumerate(pixels(q)) if c[3]>=107}

@lru_cache(None)
def match(c,colors):
    return min(colors,key=lambda p:math.dist(rgb_to_oklab(c),rgb_to_oklab(p)))

def tone(i,p,c):
    x,y=p
    r,g,b=c
    a=PAL[i]
    if i==0:
        if x<35 and x-y<10: a=a[:5]
        else:
            a=a[:1]+a[5:]
            c=tuple(min(255,round(v*1.32)) for v in c)
    if i==1:
        if (x>=36 and y>=14) or (x>=31 and y<=20 and r-g>55):
            a=a[7:]
        else: a=a[:7]
    if i==2: a=a[12:] if g-r>12 else a[:12]
    if i==6:
        if x-y>=-12:
            a=a[:7]
            c=tuple(min(255,round(v*1.65)) for v in c)
        else: a=a[:1]+a[7:12]
    if i==7:
        if x-y<=-31:
            a=a[:4]
        else:
            # Transfer only the lightness of the raw flame to the fire ramp.
            light=rgb_to_oklab(c)[0]
            return min(a[4:],key=lambda p:abs(rgb_to_oklab(p)[0]-light))
    return match(c,tuple(a))

def generate():
    sheets={}
    results={}
    for i,name in enumerate(NAMES):
        source=SOURCES[i][0]
        if source not in sheets:
            with Image.open(RAW_DIR/(source+".png")) as im:
                sheets[source]=grid(im.convert("RGB"))
        raw=sample(sheets[source],i)
        d=refine(i,{p:tone(i,p,c) for p,c in raw.items()})
        results[name]=sprite(raw),sprite(d)
    return results

def edge(d,x,y):
    return any((x+dx,y+dy) not in d for dx,dy in DIRS)


def patch(d,a,x,y,rows):
    """Local palette indices in hex, with - preserving and . erasing a sample."""
    for j,row in enumerate(rows.split()):
        for k,v in enumerate(row):
            if v=='.':
                d.pop((x+k,y+j),None)
            elif v!='-':
                d[x+k,y+j]=a[int(v,16)]


def winter(d,a,parts):
    # Reflect the sampled left wing about x+y=63.
    for x,y in list(d):
        u=x-y
        if u>=-16 or (-29<=u and x+y>63):
            del d[x,y]
    for (x,y),c in list(d.items()):
        if -29<=x-y:
            d[63-y,63-x]=c
    for x in range(64):
        for y in range(64):
            u,t=x-y,x+y-63
            if -41<=u<-26 and abs(t)<=3:
                d[x,y]=a[int(("1248821","1349821","1237721","0112110")[u%4][t+3])]
            if -18<=u<=51 and abs(t)<=min(5,(52-u)//2):
                d[x,y]=a[int("0abb65ccdd0"[t+5],16)]
    for x,y in d:
        if edge(d,x,y):
            d[x,y]=a[0]
    patch(d,a,18,39,"--5b5-- -5b635- 5b19125 b619823 5318722 -52221- --321--")
    patch(d,a,6,51,"--1231- -15b421 15b9821 1b9871- 148721- 12211--")
    # Recut the five largest detached frost clusters at their sampled centroids.
    for group in parts[1:6]:
        x,y=(round(sum(axis)/len(axis)) for axis in zip(*group))
        if len(group)>18:
            patch(d,a,x-2,y-3,"..5.. .5a4. 5aa54 5a543 45493 .493. ..3..")
        else:
            patch(d,a,x-1,y-2,".5. 5a4 a54 493 .3.")


def whip(d,a):
    # Trace the sampled fire core in winding order. Keep the source flame
    # silhouette outside the core, including the swept tip and tongues.
    path=[(17,45),(20,41),(22,36),(25,30),(28,26),(32,23),(36,22),
          (40,22),(44,24),(47,27),(49,31),(49,36),(47,41),(43,45),
          (38,47),(32,47),(27,45),(24,42),(22,39),(19,35),(18,31),
          (18,25),(20,20),(24,16),(29,13),(34,12),(39,13),(44,15),
          (48,15),(52,13),(55,10),(56,6)]
    def distance(x,y):
        best=100
        for (u,v),(r,s) in zip(path,path[1:]):
            dx,dy=r-u,s-v
            t=max(0,min(1,((x-u)*dx+(y-v)*dy)/(dx*dx+dy*dy)))
            best=min(best,math.hypot(x-u-t*dx,y-v-t*dy))
        return best
    for x,y in list(d):
        if x-y<=-30:
            if x-y<-49 or y>=57 or x<7:
                del d[x,y]
        elif sum((x+dx,y+dy) in d for dx,dy in AROUND)<4:
            del d[x,y]
    for x in range(12,59):
        for y in range(5,51):
            if x-y<=-30:
                continue
            r=distance(x,y)
            if r<2.4 and y>=10:
                d.setdefault((x,y),a[4])
            if (x,y) not in d:
                continue
            # Cut all the way to the centre of the coil. A bounded distance
            # band leaves a second, disconnected-looking arc inside the loop.
            if (21<=x<=24 and 20<=y<=32 and r>2.6 or
                25<=x<=46 and 25<=y<=44 and r>2.7):
                del d[x,y]
            elif r<2.65:
                d[x,y]=a[8 if r<0.72 else 7 if r<1.48 else 6 if r<2.12 else 5]
            else:
                d[x,y]=a[min(6,max(5,a.index(d[x,y])))]
    for x,y in list(d):
        if x-y<=-30:
            d[x,y]=a[0] if edge(d,x,y) else a[1+(x+y<62)+(x-y)%4//3]
        elif edge(d,x,y):
            d[x,y]=a[4]
    patch(d,a,12,42,"-00---- 03100-- -123210 01233210 02122110 -01111020 --0000010 -------00")
    patch(d,a,7,51,"--00-- -03210 032210 02110- 0110-- .00---")
    patch(d,a,50,4,"......4.. .....454. ....4654. ...46754. ..457654. .4568754-")
    patch(d,a,25,7,"-----44 --44454 -455654 4566654 -55665-")
    # Leave daylight between the tip and the coil, also at half size.
    patch(d,a,25,20,"..44 .4554")
    patch(d,a,40,17,"... .... 444. 56654")
    patch(d,a,45,40,"------44 -----454 ----4654 ---56754 --56754")
    # Separate the two strands at the crossing with a deep red shadow.
    for x,y in d:
        if 34<=y<=43 and 16<=x<=27:
            t=x-round(21-(y-38)*0.44)
            if abs(t)<=3:
                d[x,y]=a[(4,5,7,8,7,5,4)[t+3]]
    patch(d,a,13,43,"31200- 123210 -233210")
    patch(d,a,51,6,"--44 -454 45654 46765")
    # Patch edits and spur removal expose new edges on both sides of the lash.
    for x,y in trim_spurs(d):
        if edge(d,x,y):
            d[x,y]=a[0] if d[x,y] in a[:4] else a[4]


def refine(i,d):
    a=PAL[i]
    parts=sorted(regions(set(d)),key=lambda g:(-len(g),min(g)))
    if not parts:
        raise RuntimeError(f"Empty source for {NAMES[i]}")
    d={p:d[p] for p in parts[0]}
    empty={(x,y) for x in range(64) for y in range(64)}-set(d)
    for hole in regions(empty):
        if len(hole)<=10:
            for x,y in hole:
                d[x,y]=a[8] if i==7 else Counter(
                    d[x+dx,y+dy] for dx,dy in AROUND if (x+dx,y+dy) in d
                ).most_common(1)[0][0]
    if i==3:
        winter(d,a,parts)
        return d
    if i==7:
        whip(d,a)
        return d
    if i==6:
        d={p:c for p,c in d.items() if p[1]<49}
        d={(x-3,y+3):c for (x,y),c in d.items()}
    # Outline only the existing silhouette. Keep internal shadows off the ink ramp.
    for (x,y),c in list(d.items()):
        if edge(d,x,y):
            d[x,y]=a[12] if i==2 and x>=42 and y>=18 else a[0]
        elif c==a[0]:
            d[x,y]=a[1]
        if i==2:
            if x>=43 and y>=18 and not edge(d,x,y):
                dist=min((k for k in range(1,5) if (x+k,y) not in d or (x,y+k) not in d),default=5)
                if dist<=3:
                    d[x,y]=a[(14 if (x+y)%7<5 else 15) if dist<=2 else 13]
            if 23<=y<=52 and x<41 and not edge(d,x,y):
                t=x+y-60
                phase=(y+(t if (y//5)%2 else -t)//2)%5
                d[x,y]=a[(4,5,1,2,1)[phase] if t<3 else (6,4,1,1,7)[phase]]
    if i==4:
        for x,y in ((15,26),(28,26),(38,25)):
            patch(d,a,x-1,y-1,"-1- 172 -2-")
        patch(d,a,30,44,"-----5 ----54 ---541 --541- -541-5 541-54 41-54- 1-54-- -54---")
        patch(d,a,18,30,"-67- -56- -45- -34-")
    if i==5:
        # Consolidate isolated midtones without losing lava and metal glints.
        for (x,y),c in sorted(d.items()):
            if c in a[1:6]+a[8:13] and not edge(d,x,y):
                near=Counter(d.get((x+dx,y+dy)) for dx,dy in AROUND)
                color,count=near.most_common(1)[0]
                if not near[c] and count>=3 and color in a[1:]:
                    d[x,y]=color
        patch(d,a,37,55,"21 0.")
    if i==1:
        patch(d,a,48,20,"--bc58 --bc58 -abc58 -bc58 -bc5")
        patch(d,a,37,34,"----9ab ---9abb --9abbc -9abcc9 9abca9")
    if i==0:
        patch(d,a,27,8,".00000- .0879b- ..0----")
        patch(d,a,34,38,"-890 .00-")
        patch(d,a,45,35,"..")
        patch(d,a,43,21,"---88899 --78889 --7889 --789 -778 -78")
        patch(d,a,39,31,"---7889 --6789 -6789 6789")
        trim_spurs(d)
        for (x,y),c in list(d.items()):
            if edge(d,x,y):
                d[x,y]=a[0]
            elif x<32 and 35<=y<=48 and (x+y)==57:
                d[x,y]=a[4] if y%6<4 else a[2]
            elif c==a[2] and x<33 and (x+y)<59:
                d[x,y]=a[3]
    if i==6:
        patch(d,a,9,49,"..0ab980. .0a9980.. 0b9400... 090450... ...04....")
        patch(d,a,46,8,"--40 -450")
        patch(d,a,51,13,"-0.. 040.")
        patch(d,a,34,15,"-5432-")
        patch(d,a,20,40,"-acdc- -89a9-")
    return trim_spurs(d)


def trim_spurs(d):
    # Cull terminal single-pixel spurs, leaving diagonal corners intact.
    while True:
        spurs = [(x,y) for x,y in d
                 if sum((x+dx,y+dy) in d for dx,dy in DIRS)<2]
        if not spurs:
            return d
        for p in spurs:
            del d[p]


def regions(points):
    while points:
        stack=[points.pop()]
        region=set(stack)
        while stack:
            x,y=stack.pop()
            for dx,dy in DIRS:
                p=x+dx,y+dy
                if p in points:
                    points.remove(p)
                    region.add(p)
                    stack.append(p)
        yield region

def verify_blade(im,parts):
    if len(parts)!=6 or any(not 9<=len(g)<=25 for g in parts[1:]):
        raise RuntimeError("Expected five detached frost diamonds")
    for group in parts[1:]:
        if any(im.getpixel(p)[:3] not in PAL[3][3:] for p in group):
            raise RuntimeError("Dark outline on frost")
    # Eleven x+y rails measure 11/sqrt(2) pixels across the blade.
    for t,index in enumerate((0,10,11,11,6,5,12,12,13,13,0),58):
        rail=[im.getpixel((x,t-x)) for x in range(64) if -14<=2*x-t<=40]
        if set(rail)!={PAL[3][index]+(255,)}:
            raise RuntimeError(f"Blade discontinuity on x+y={t}")
    if any(x-y>=-14 and abs(x+y-63)>5 for x,y in parts[0]):
        raise RuntimeError("Excess blade width")


def verify_whip(d):
    a=PAL[7]
    if set(d.values())!=set(a) or any(r<=b for r,g,b in a[4:]):
        raise RuntimeError("Expected four iron and five warm fire tones")
    # One open coil, with no second arc, pinholes or bridges to the tip.
    empty={(x,y) for x in range(64) for y in range(64)}-set(d)
    holes=[s for s in regions(empty) if (0,0) not in s]
    aperture={(x,y) for x in range(30,42) for y in range(28,43)}
    if len(holes)!=1 or len(holes[0])<300 or not aperture<=holes[0]:
        raise RuntimeError("Whip aperture")
    for (x,y),c in d.items():
        if sum((x+dx,y+dy) in d for dx,dy in DIRS)<2:
            raise RuntimeError("Whip spur")
        if edge(d,x,y) and c!=(a[0] if c in a[:4] else a[4]):
            raise RuntimeError(f"Incomplete whip outline at {x,y}")


def verify(results):
    if list(results)!=NAMES or len(results)!=8:
        raise RuntimeError("Incomplete batch")
    metrics={}
    sizes=[(50,52),(50,52),(57,58),(50,52),(50,56),(52,56),(46,48),(50,56)]
    for i,(name,(_,im)) in enumerate(results.items()):
        values=audit(im)
        l,t,r,b=im.getbbox()
        span=max(r-l,b-t)
        margin=min(l,t,64-r,64-b)
        low,high=sizes[i]
        if not low<=span<=high or margin<3:
            raise RuntimeError(f"{name} span {span}, margin {margin}")
        note=f"Span {span} px   /   margin {margin} px"
        d={(j%64,j//64):c[:3] for j,c in enumerate(pixels(im)) if c[3]}
        parts=sorted(regions(set(d)),key=len,reverse=True)
        if i!=3 and len(parts)!=1:
            raise RuntimeError(name+" disconnected")
        if not set(d.values())<=set(PAL[i]) or not 8<=values[0]<=16:
            raise RuntimeError(name+" palette")
        if i==0:
            for x,y in d:
                if edge(d,x,y) and d[x,y]!=PAL[i][0]:
                    raise RuntimeError("Incomplete axe outline")
                if all(d.get((x+u,y+v))==PAL[i][0] for u in (0,1) for v in (0,1)):
                    raise RuntimeError("Double axe outline")
        if i==2:
            if any(c!=PAL[i][12] for (x,y),c in d.items() if x>=42 and y>=18 and edge(d,x,y)):
                raise RuntimeError("Open green edge")
        if i==3:
            verify_blade(im,parts)
            note=f"{span} px   /   0 jumps   /   5 crystals"
        if i==4 and not 8<=values[0]<=10:
            raise RuntimeError("Steel palette")
        if i==6:
            light=im.convert("L")
            face=[light.getpixel(p) for p,c in d.items() if c!=PAL[i][0]]
            mean=sum(face)/len(face)
            if mean<105 or not set(PAL[i][4:6])<=set(d.values()):
                raise RuntimeError(f"Staff highlights or luminance {mean}")
            note=f"{span} px   /   mean luma {mean:.1f}"
        if i==7:
            verify_whip(d)
            note=f"{span} px   /   4 iron + 5 flame"
        metrics[name]=values,note
    return metrics

def png(im):
    buf=BytesIO()
    # Use the same encoder settings as Batch 1A and save_asset_png.
    im.save(buf,format="PNG",optimize=True)
    return buf.getvalue()

def main():
    first=generate()
    metrics=verify(first)
    match.cache_clear()
    rgb_to_oklab.cache_clear()
    second=generate()
    verify(second)
    outputs={}
    for name,(_,im) in first.items():
        other=second[name][1]
        data=png(im)
        if im.tobytes()!=other.tobytes() or data!=png(other):
            raise RuntimeError(f"Unstable output: {name}")
        outputs[ROOT/(name+".png")]=data
        print(name,metrics[name])
    outputs[QA]=png(board(first,metrics))
    for path,data in outputs.items():
        path.write_bytes(data)
        if path.read_bytes()!=data: raise RuntimeError(str(path))

if __name__=="__main__":
    main()
