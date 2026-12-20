#!/usr/bin/env python3
"""叠号Muse 图标：深蓝紫渐变 + 两个交叠聊天气泡（双账号），全出血无透明角。"""
import os
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ICON = os.path.join(ROOT, "MuseAccounts", "Assets.xcassets", "AppIcon.appiconset")
LAUNCH = os.path.join(ROOT, "MuseAccounts", "Assets.xcassets", "LaunchImage.imageset")
SIZES = [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024]

def master(size=1024):
    img = Image.new("RGB", (size, size))
    top, bottom = (10, 60, 180), (110, 60, 220)
    px = img.load()
    for y in range(size):
        t = y / size
        c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
        for x in range(size):
            px[x, y] = c
    d = ImageDraw.Draw(img, "RGBA")
    s = size / 1024
    # 后气泡（半透明白）
    d.rounded_rectangle([300*s, 250*s, 820*s, 640*s], radius=110*s, fill=(255,255,255,110))
    d.polygon([(650*s, 630*s), (760*s, 630*s), (700*s, 760*s)], fill=(255,255,255,110))
    # 前气泡（实白）
    d.rounded_rectangle([190*s, 380*s, 710*s, 770*s], radius=110*s, fill=(255,255,255,255))
    d.polygon([(300*s, 760*s), (430*s, 760*s), (330*s, 890*s)], fill=(255,255,255,255))
    # 前气泡三点
    for cx in (350, 450, 550):
        d.ellipse([(cx-34)*s, 540*s, (cx+34)*s, 608*s], fill=(40, 90, 220, 255))
    return img

def main():
    os.makedirs(ICON, exist_ok=True); os.makedirs(LAUNCH, exist_ok=True)
    m = master()
    for sz in SIZES:
        m.resize((sz, sz), Image.LANCZOS).save(os.path.join(ICON, f"AppIcon-{sz}.png"))
    for name, sz in [("LaunchImage.png", 256), ("LaunchImage@2x.png", 512), ("LaunchImage@3x.png", 768)]:
        m.resize((sz, sz), Image.LANCZOS).save(os.path.join(LAUNCH, name))
    print("icon done", m.getpixel((0,0)), m.getpixel((1023,1023)))

if __name__ == "__main__":
    main()
