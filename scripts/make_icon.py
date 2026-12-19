#!/usr/bin/env python3
"""插件市场图标：蓝紫渐变 + 白色四宫格拼图块，生成全部尺寸。"""
import json
import os
from PIL import Image, ImageDraw

BASE = os.path.join(os.path.dirname(__file__), "..", "PluginMarket",
                    "Assets.xcassets", "AppIcon.appiconset")
SIZES = [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024]


def make_master(size=1024):
    img = Image.new("RGB", (size, size))
    top = (0, 112, 227)      # #0071e3
    bottom = (89, 86, 214)   # 紫
    px = img.load()
    for y in range(size):
        t = y / size
        # 对角渐变近似：按 y 混合
        r = int(top[0] + (bottom[0] - top[0]) * t)
        g = int(top[1] + (bottom[1] - top[1]) * t)
        b = int(top[2] + (bottom[2] - top[2]) * t)
        for x in range(size):
            px[x, y] = (r, g, b)
    d = ImageDraw.Draw(img, "RGBA")
    # 四宫格圆角块（右上半透明）
    margin, gap = 212, 36
    cell = (size - margin * 2 - gap) // 2
    radius = 64
    cells = [(0, 0, 255), (1, 0, 150), (0, 1, 210), (1, 1, 255)]
    for cx, cy, alpha in cells:
        x0 = margin + cx * (cell + gap)
        y0 = margin + cy * (cell + gap)
        d.rounded_rectangle([x0, y0, x0 + cell, y0 + cell],
                            radius=radius, fill=(255, 255, 255, alpha))
    # 中心小圆点
    c = size // 2
    d.ellipse([c - 46, c - 46, c + 46, c + 46], fill=(0, 112, 227, 255))
    d.ellipse([c - 46, c - 46, c + 46, c + 46], outline=(255, 255, 255, 255), width=14)
    return img


def main():
    os.makedirs(BASE, exist_ok=True)
    master = make_master()
    images = []
    idiom = {20: ("iphone", "2x"), 29: ("iphone", "2x"), 40: ("iphone", "2x"),
             58: ("iphone", "2x"), 60: ("iphone", "3x"), 76: ("ipad", "1x"),
             80: ("iphone", "2x"), 87: ("iphone", "3x"), 120: ("iphone", "2x"),
             152: ("ipad", "2x"), 167: ("ipad", "2x"), 180: ("iphone", "3x"),
             1024: ("ios-marketing", "1x")}
    point = {20: "20x20", 29: "29x29", 40: "20x20", 58: "29x29", 60: "20x20",
             76: "76x76", 80: "40x40", 87: "29x29", 120: "60x60",
             152: "76x76", 167: "83.5x83.5", 180: "60x60", 1024: "1024x1024"}
    for s in SIZES:
        name = f"AppIcon-{s}.png"
        master.resize((s, s), Image.LANCZOS).save(os.path.join(BASE, name))
        images.append({"filename": name, "idiom": idiom[s][0],
                       "scale": idiom[s][1], "size": point[s]})
    with open(os.path.join(BASE, "Contents.json"), "w") as f:
        json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, f, indent=2)
    print("icons done", len(SIZES))


if __name__ == "__main__":
    main()


def make_launch():
    """启动图：透明底白色四宫格图标，居中显示在蓝底上。"""
    import json as _json
    out = os.path.join(os.path.dirname(__file__), "..", "PluginMarket",
                       "Assets.xcassets", "LaunchImage.imageset")
    os.makedirs(out, exist_ok=True)
    for scale, size in [(1, 160), (2, 320), (3, 480)]:
        img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        d = ImageDraw.Draw(img)
        margin = int(size * 0.06)
        gap = int(size * 0.045)
        cell = (size - margin * 2 - gap) // 2
        radius = int(size * 0.08)
        for cx, cy, alpha in [(0, 0, 255), (1, 0, 150), (0, 1, 210), (1, 1, 255)]:
            x0 = margin + cx * (cell + gap)
            y0 = margin + cy * (cell + gap)
            d.rounded_rectangle([x0, y0, x0 + cell, y0 + cell],
                                radius=radius, fill=(255, 255, 255, alpha))
        name = "LaunchImage.png" if scale == 1 else f"LaunchImage@{scale}x.png"
        img.save(os.path.join(out, name))
    print("launch image done")


make_launch()
