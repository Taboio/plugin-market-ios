#!/usr/bin/env python3
"""叠号群聊图标：微信绿底 + 白色聊天气泡（三个绿点），自己画。

生成全部尺寸 AppIcon（1024 母版）和启动图 LaunchImage。
只依赖 Pillow；本地和 CI（打包前）都能跑，PNG 不进仓库。
"""
import json
import os

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "MuseGroup", "Assets.xcassets")
GREEN = (7, 193, 96)        # 微信绿 #07C160
GREEN_TOP = (10, 208, 107)
GREEN_BOTTOM = (5, 173, 84)
SIZES = [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024]


def draw_bubble(draw, size, fill=(255, 255, 255), dot=GREEN):
    """在 size×size 画布上画白色气泡 + 三个绿点，坐标按 1024 母版缩放。"""
    s = size / 1024.0

    def p(x, y):
        return (x * s, y * s)

    # 气泡尾巴（先画，根部被气泡本体盖住）
    draw.polygon([p(308, 620), p(308, 858), p(552, 668)], fill=fill)
    # 气泡本体
    draw.rounded_rectangle(
        [p(168, 192), p(856, 704)], radius=int(158 * s), fill=fill)
    # 三个绿点
    r = 47 * s
    for cx in (372, 512, 652):
        draw.ellipse([cx * s - r, 448 * s - r, cx * s + r, 448 * s + r],
                     fill=dot)


def make_master(size=1024):
    img = Image.new("RGB", (size, size))
    px = img.load()
    for y in range(size):
        t = y / size
        row = tuple(int(GREEN_TOP[i] + (GREEN_BOTTOM[i] - GREEN_TOP[i]) * t)
                    for i in range(3))
        for x in range(size):
            px[x, y] = row
    # 气泡投影
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle([168, 216, 856, 728], radius=158,
                         fill=(0, 90, 45, 110))
    shadow = shadow.filter(ImageFilter.GaussianBlur(26))
    img = Image.alpha_composite(img.convert("RGBA"), shadow)
    draw_bubble(ImageDraw.Draw(img), size)
    return img.convert("RGB")


def make_icons():
    out = os.path.join(ASSETS, "AppIcon.appiconset")
    os.makedirs(out, exist_ok=True)
    master = make_master()
    idiom = {20: ("iphone", "2x"), 29: ("iphone", "2x"), 40: ("iphone", "2x"),
             58: ("iphone", "2x"), 60: ("iphone", "3x"), 76: ("ipad", "1x"),
             80: ("iphone", "2x"), 87: ("iphone", "3x"), 120: ("iphone", "2x"),
             152: ("ipad", "2x"), 167: ("ipad", "2x"), 180: ("iphone", "3x"),
             1024: ("ios-marketing", "1x")}
    point = {20: "20x20", 29: "29x29", 40: "20x20", 58: "29x29", 60: "20x20",
             76: "76x76", 80: "40x40", 87: "29x29", 120: "60x60",
             152: "76x76", 167: "83.5x83.5", 180: "60x60", 1024: "1024x1024"}
    images = []
    for s in SIZES:
        name = f"AppIcon-{s}.png"
        master.resize((s, s), Image.LANCZOS).save(os.path.join(out, name))
        images.append({"filename": name, "idiom": idiom[s][0],
                       "scale": idiom[s][1], "size": point[s]})
    with open(os.path.join(out, "Contents.json"), "w") as f:
        json.dump({"images": images,
                   "info": {"author": "xcode", "version": 1}}, f, indent=2)
    print("icons done", len(SIZES))


def make_launch():
    """启动图：透明底白气泡，居中显示在绿色 LaunchBackground 上。"""
    out = os.path.join(ASSETS, "LaunchImage.imageset")
    os.makedirs(out, exist_ok=True)
    images = []
    for scale, size in [(1, 160), (2, 320), (3, 480)]:
        img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        draw_bubble(ImageDraw.Draw(img), size)
        name = "LaunchImage.png" if scale == 1 else f"LaunchImage@{scale}x.png"
        img.save(os.path.join(out, name))
        images.append({"filename": name, "idiom": "universal",
                       "scale": f"{scale}x"})
    with open(os.path.join(out, "Contents.json"), "w") as f:
        json.dump({"images": images,
                   "info": {"author": "xcode", "version": 1}}, f, indent=2)
    print("launch image done")


if __name__ == "__main__":
    make_icons()
    make_launch()
    # 内置素材包（壁纸/表情包/预设头像/插图）顺带生成，CI 流程不用改
    try:
        import make_assets
        make_assets.main()
    except Exception as exc:  # 素材生成失败不能挡打包，但要喊出来
        print("WARNING make_assets failed:", exc)
