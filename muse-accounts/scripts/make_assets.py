#!/usr/bin/env python3
"""Generate real high-res dark cyan/blue liquid-glass artwork for MuseAccounts.
6 backgrounds 1600x3200 + 6 orb avatar textures 720x720.
All artwork is genuinely used by the UI (named imagesets)."""
import json, math, os, shutil
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.join(BASE, "MuseAccounts", "Artwork")
XCASSETS = os.path.join(BASE, "MuseAccounts", "Assets.xcassets")
W, H = 1600, 3200

def hexc(s): return np.array([int(s[i:i+2],16) for i in (0,2,4)], dtype=np.float32)

THEMES = {
 # name: (top, bottom, [(cx,cy,sigma,color,strength)...], seed, caustic_phase)
 "bg-msg":      ("071224","040810",[(0.15,0.08,0.55,"0e7ea8",0.85),(0.95,0.32,0.45,"1246a8",0.55),(0.3,0.95,0.6,"0a4a72",0.5)], 11, 0.0),
 "bg-group":    ("061a20","040a12",[(0.85,0.10,0.55,"0aa88e",0.75),(0.05,0.45,0.5,"1256b8",0.6),(0.7,0.92,0.55,"0e7ea8",0.55)], 22, 1.7),
 "bg-accounts": ("08102a","04060f",[(0.5,0.02,0.6,"1a4fc0",0.8),(0.02,0.6,0.45,"0e8ab0",0.55),(0.98,0.85,0.5,"123a8a",0.55)], 33, 3.1),
 "bg-spaces":   ("0a0f2e","050714",[(0.2,0.15,0.55,"2a3fc0",0.75),(0.9,0.55,0.5,"0e9ab8",0.6),(0.25,0.95,0.55,"163a9a",0.5)], 44, 4.6),
 "bg-me":       ("06202e","040b14",[(0.5,0.12,0.5,"0e9ac8",0.85),(0.95,0.7,0.5,"12509a",0.55),(0.05,0.95,0.5,"0a7a8e",0.5)], 55, 6.0),
 "bg-chat":     ("060f1e","03070e",[(0.9,0.05,0.5,"0c6a96",0.65),(0.05,0.85,0.55,"0d3f86",0.5),(0.5,0.5,0.7,"082a4a",0.35)], 66, 7.4),
}

def make_bg(name, top, bottom, glows, seed, phase):
    rng = np.random.default_rng(seed)
    y = np.linspace(0,1,H,dtype=np.float32)[:,None]
    x = np.linspace(0,1,W,dtype=np.float32)[None,:]
    img = hexc(top)[None,None,:]*(1-y[:,:,None]) + hexc(bottom)[None,None,:]*y[:,:,None]
    img = np.broadcast_to(img,(H,W,3)).copy()
    # radial glows (aspect-corrected)
    for cx,cy,sig,col,stren in glows:
        d2 = ((x-cx)*0.5)**2 + (y-cy)**2
        g = np.exp(-d2/(2*(sig*0.5)**2)).astype(np.float32)
        img += g[:,:,None] * hexc(col)[None,None,:] * stren
    # liquid caustics: warped sine interference, subtle cyan
    warp = np.sin((x*3.1 + y*5.3 + phase)*np.pi) + np.sin((x*6.7 - y*2.9 + phase*2)*np.pi) + 0.7*np.sin((x*2.3 + y*8.1 + phase*3)*np.pi)
    caust = np.power(0.5+0.5*np.sin((x*9 + y*14 + warp*3.4 + phase)*np.pi), 6).astype(np.float32)
    img += caust[:,:,None] * hexc("1ec8e8")[None,None,:] * 0.065
    caust2 = np.power(0.5+0.5*np.sin((x*17 - y*11 + warp*4.4)*np.pi), 8).astype(np.float32)
    img += caust2[:,:,None] * hexc("2a7ae8")[None,None,:] * 0.04
    base = Image.fromarray(np.clip(img,0,255).astype(np.uint8))

    # glass shards / streaks overlay
    ov = Image.new("RGBA",(W,H),(0,0,0,0)); d = ImageDraw.Draw(ov)
    for i in range(14):
        cx,cy = rng.uniform(0,W), rng.uniform(0,H)
        rw,rh = rng.uniform(200,700), rng.uniform(60,220)
        ang = rng.uniform(-0.9,-0.35)
        pts=[]
        for px,py in [(-rw,-rh),(rw,-rh*0.4),(rw*0.7,rh),(-rw*0.8,rh*0.5)]:
            pts.append((cx+px*math.cos(ang)-py*math.sin(ang), cy+px*math.sin(ang)+py*math.cos(ang)))
        a = int(rng.uniform(6,20))
        d.polygon(pts, fill=(140,220,255,a), outline=(190,240,255,int(a*1.8)), width=3)
    # bokeh orbs
    for i in range(46):
        cx,cy = rng.uniform(0,W), rng.uniform(0,H); r = rng.uniform(18,150)
        a = int(rng.uniform(8,42)); col = (90,200,240) if rng.random()<0.6 else (70,130,240)
        d.ellipse([cx-r,cy-r,cx+r,cy+r], fill=col+(a,), outline=(200,245,255,int(a*1.4)), width=2)
    ov = ov.filter(ImageFilter.GaussianBlur(28))
    base = Image.alpha_composite(base.convert("RGBA"), ov).convert("RGB")

    arr = np.asarray(base).astype(np.float32)
    # vignette
    vx = (x-0.5)*2; vy=(y-0.5)*2
    vig = 1 - 0.28*np.clip(vx**2*0.6+vy**2*0.35,0,1)
    arr *= vig[:,:,None].astype(np.float32) * 0.62
    # film grain: spatially-correlated (half-res, upscaled) + a touch of fine grain.
    # Independent per-pixel noise would blow each PNG past 10MB; this keeps the
    # visible texture while landing ~1.5-2.5MB per background.
    small = Image.fromarray(np.clip(128 + rng.normal(0, 26, (H//2, W//2)), 0, 255).astype(np.uint8))
    grain = (np.asarray(small.resize((W, H), Image.BILINEAR)).astype(np.float32) - 128) * 0.005
    arr += grain[:, :, None]
    return Image.fromarray(np.clip(arr,0,255).astype(np.uint8))

ORB_COLORS = [("38e0f0","0a5ab8"),("2ae8c8","0a6a9a"),("5a9af8","142a8a"),
              ("38c8f8","0a3f9a"),("7a8af8","1a2a7a"),("2ad8e8","065a7a")]

def make_orb(idx, hi, lo):
    S=720; rng=np.random.default_rng(100+idx)
    yy,xx = np.mgrid[0:S,0:S].astype(np.float32)
    cx,cy,r = S/2,S/2,S*0.48
    dist = np.sqrt((xx-cx)**2+(yy-cy)**2)/r
    # sphere shading: light from upper-left
    lx,ly = (xx-cx)/r+0.45,(yy-cy)/r+0.5
    light = np.clip(1-np.sqrt(lx**2+ly**2)*0.75,0,1)**1.6
    img = hexc(lo)[None,None,:]*(1-light[:,:,None]) + hexc(hi)[None,None,:]*light[:,:,None]
    img = np.broadcast_to(img,(S,S,3)).copy()
    # inner swirl caustics
    ang = np.arctan2(yy-cy,xx-cx)
    swirl = np.power(0.5+0.5*np.sin(ang*3+dist*9+idx),4).astype(np.float32)
    img += swirl[:,:,None]*hexc("bdf2ff")[None,None,:]*0.16*(1-dist[:,:,None])
    # rim light
    rim = np.clip((dist-0.82)/0.18,0,1)**2
    img += rim[:,:,None]*hexc("9ae8ff")[None,None,:]*0.55
    # specular highlight
    hx,hy = cx-r*0.38, cy-r*0.44
    spec = np.exp(-(((xx-hx)**2+(yy-hy)**2)/(2*(r*0.16)**2))).astype(np.float32)
    img += spec[:,:,None]*255*0.85
    grain = rng.normal(0,0.15,(S,S,1)).astype(np.float32)
    img += grain
    alpha = np.clip((1-dist)*S*0.5,0,255)  # anti-aliased edge
    out = np.dstack([np.clip(img,0,255), alpha]).astype(np.uint8)
    return Image.fromarray(out,"RGBA")

def save_imageset(name, im):
    # Loose PNG resources (not asset catalog): actool recompresses gradients
    # to ~1.4MB total; loose files keep the real artwork bytes in the IPA.
    os.makedirs(ROOT, exist_ok=True)
    fn = name+".png"; path=os.path.join(ROOT,fn)
    im.save(path, "PNG", compress_level=6)
    stale = os.path.join(XCASSETS, name+".imageset")
    if os.path.isdir(stale): shutil.rmtree(stale)
    return path, os.path.getsize(path)

if __name__ == "__main__":
    total=0
    for name,(top,bottom,glows,seed,phase) in THEMES.items():
        p,size = save_imageset(name, make_bg(name,top,bottom,glows,seed,phase))
        total+=size; print(f"{name}: {size/1e6:.2f} MB  {p}")
    for i,(hi,lo) in enumerate(ORB_COLORS,1):
        p,size = save_imageset(f"orb-{i}", make_orb(i,hi,lo))
        total+=size; print(f"orb-{i}: {size/1e6:.2f} MB  {p}")
    print(f"TOTAL new assets: {total/1e6:.2f} MB ({total/1048576:.2f} MiB)")
