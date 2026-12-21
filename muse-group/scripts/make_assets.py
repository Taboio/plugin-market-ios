#!/usr/bin/env python3
"""叠号群聊内置素材包：聊天壁纸 / 表情包 / 预设头像 / 插图，自己画。

全部是 App 里真能用的素材（壁纸可在「我的」里选、表情包在聊天里点发、
预设头像可在「我的」里选了上传），不是填充文件。
生成到 MuseGroup/Resources/，打包时由 make_icon.py 顺带调用（CI 已跑它），
也可以单独跑：python3 scripts/make_assets.py
只依赖 Pillow；中文字体自动找系统字体（macOS PingFang / Linux Noto CJK）。
"""
import math
import os
import random

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "MuseGroup", "Resources")

FONT_CANDIDATES = [
    "/System/Library/Fonts/PingFang.ttc",
    "/System/Library/Fonts/STHeiti Medium.ttc",
    "/System/Library/Fonts/Hiragino Sans GB.ttc",
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc",
    "/usr/share/fonts/truetype/noto/NotoSansCJK-Bold.ttc",
]


def font(size):
    for path in FONT_CANDIDATES:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except Exception:
                pass
    return ImageFont.load_default()


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def gradient(w, h, top, bottom, diagonal=True):
    small_w, small_h = 64, 64
    img = Image.new("RGB", (small_w, small_h))
    px = img.load()
    for y in range(small_h):
        for x in range(small_w):
            t = (y / small_h * 0.75 + x / small_w * 0.25) if diagonal else y / small_h
            px[x, y] = lerp(top, bottom, t)
    return img.resize((w, h), Image.BICUBIC)


def add_blobs(img, rng, colors, count=14, alpha=70):
    w, h = img.size
    layer = Image.new("RGBA", (w // 4, h // 4), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for _ in range(count):
        cx, cy = rng.uniform(0, w // 4), rng.uniform(0, h // 4)
        r = rng.uniform(w // 10, w // 3) / 4
        c = rng.choice(colors)
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=c + (alpha,))
    layer = layer.resize((w, h), Image.BICUBIC).filter(ImageFilter.GaussianBlur(36))
    return Image.alpha_composite(img.convert("RGBA"), layer).convert("RGB")


def add_grain(img, amount=0.07, sigma=28):
    noise = Image.effect_noise(img.size, sigma).convert("RGB")
    return Image.blend(img, noise, amount)


def add_dots(img, rng, color=(255, 255, 255), count=260, alpha=46):
    w, h = img.size
    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for _ in range(count):
        x, y = rng.uniform(0, w), rng.uniform(0, h)
        r = rng.uniform(2, 9)
        d.ellipse([x - r, y - r, x + r, y + r], fill=color + (alpha,))
    return Image.alpha_composite(img.convert("RGBA"), layer).convert("RGB")


# ---------------------------------------------------------------- 壁纸
WALLPAPERS = [
    ("清新绿", (196, 240, 214), (120, 214, 168), [(255, 255, 255), (46, 204, 140), (180, 255, 210)]),
    ("天空蓝", (186, 226, 255), (110, 178, 250), [(255, 255, 255), (90, 160, 255), (200, 235, 255)]),
    ("晚霞橙", (255, 214, 170), (255, 150, 120), [(255, 240, 210), (255, 120, 90), (255, 190, 140)]),
    ("樱花粉", (255, 224, 236), (255, 170, 205), [(255, 255, 255), (255, 140, 190), (255, 205, 225)]),
    ("薰衣草", (226, 216, 255), (170, 150, 245), [(255, 255, 255), (150, 120, 255), (215, 200, 255)]),
    ("深海蓝", (28, 78, 140), (10, 34, 78), [(80, 180, 255), (30, 120, 200), (160, 220, 255)]),
    ("奶茶棕", (245, 226, 200), (214, 178, 138), [(255, 248, 235), (190, 145, 100), (240, 210, 175)]),
    ("薄荷青", (200, 248, 240), (120, 225, 210), [(255, 255, 255), (60, 205, 190), (190, 250, 240)]),
    ("星空夜", (38, 44, 96), (12, 14, 44), [(120, 140, 255), (255, 220, 160), (90, 200, 255)]),
    ("柠檬黄", (255, 246, 190), (255, 222, 110), [(255, 255, 240), (255, 200, 60), (255, 235, 170)]),
    ("珊瑚红", (255, 205, 190), (255, 140, 130), [(255, 240, 230), (255, 110, 100), (255, 190, 170)]),
    ("森林绿", (170, 225, 190), (80, 175, 120), [(230, 255, 240), (50, 160, 105), (180, 240, 205)]),
    ("葡萄紫", (215, 195, 250), (155, 120, 230), [(245, 240, 255), (135, 95, 225), (205, 185, 250)]),
    ("蜜桃粉", (255, 232, 215), (255, 190, 165), [(255, 250, 240), (255, 160, 140), (255, 215, 195)]),
    ("雾霾蓝", (205, 222, 240), (150, 180, 215), [(245, 250, 255), (120, 160, 205), (195, 218, 240)]),
    ("抹茶绿", (232, 242, 205), (185, 215, 150), [(250, 255, 240), (160, 200, 120), (222, 240, 195)]),
]


def make_wallpapers():
    out = os.path.join(RES, "Wallpapers")
    os.makedirs(out, exist_ok=True)
    for i, (name, top, bottom, blobs) in enumerate(WALLPAPERS, 1):
        rng = random.Random(1000 + i)
        img = gradient(1290, 2796, top, bottom)
        img = add_blobs(img, rng, blobs, count=16, alpha=64)
        # 斜向光带
        layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        for k in range(5):
            x0 = rng.uniform(-400, 1290)
            d.polygon([(x0, 2796), (x0 + 260, 2796), (x0 + 1100, 0), (x0 + 840, 0)],
                      fill=(255, 255, 255, 26))
        img = Image.alpha_composite(img.convert("RGBA"),
                                    layer.filter(ImageFilter.GaussianBlur(30))).convert("RGB")
        img = add_dots(img, rng, count=320, alpha=40)
        img = add_grain(img, amount=0.10)
        img.save(os.path.join(out, f"wallpaper-{i:02d}.jpg"), quality=93)
    print("wallpapers done", len(WALLPAPERS))


# ---------------------------------------------------------------- 表情包
STICKERS = ["爸爸", "来了", "收到", "哈哈", "好的", "谢谢", "晚安", "加油",
            "在呢", "报到", "想你", "抱抱", "点赞", "厉害", "无语", "开心",
            "困了", "饿了", "冲呀", "等等", "看看", "真棒", "爱你", "早安",
            "午安", "别急", "马上", "搞定", "出发", "回家", "吃饭", "睡觉",
            "玩耍", "学习", "工作", "休息", "摸摸", "亲亲", "生气", "害怕",
            "惊喜", "疑问", "同意", "拒绝", "拜拜", "欢迎", "恭喜", "发财"]
STICKER_BG = [((255, 236, 200), (255, 205, 140)), ((210, 240, 255), (160, 210, 255)),
              ((255, 220, 232), (255, 180, 210)), ((214, 248, 224), (160, 232, 190)),
              ((232, 222, 255), (198, 180, 255)), ((255, 228, 210), (255, 190, 160))]


def draw_face(d, cx, cy, r, variant, ink=(70, 50, 40), face_fill=(255, 224, 178)):
    # 脸
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=face_fill,
              outline=face_fill, width=max(3, r // 28))
    eye_y = cy - r * 0.18
    eye_dx = r * 0.38
    ew = max(4, r // 16)
    if variant % 4 == 0:      # 圆眼睛
        for s in (-1, 1):
            d.ellipse([cx + s * eye_dx - ew, eye_y - ew * 1.4,
                       cx + s * eye_dx + ew, eye_y + ew * 1.4], fill=ink)
    elif variant % 4 == 1:    # 笑弯眼
        for s in (-1, 1):
            d.arc([cx + s * eye_dx - r * 0.16, eye_y - r * 0.12,
                   cx + s * eye_dx + r * 0.16, eye_y + r * 0.14],
                  start=200, end=340, fill=ink, width=ew)
    elif variant % 4 == 2:    # 眨眼
        d.ellipse([cx - eye_dx - ew, eye_y - ew * 1.4,
                   cx - eye_dx + ew, eye_y + ew * 1.4], fill=ink)
        d.line([cx + eye_dx - r * 0.14, eye_y, cx + eye_dx + r * 0.14, eye_y],
               fill=ink, width=ew)
    else:                     # 困眼
        for s in (-1, 1):
            d.line([cx + s * eye_dx - r * 0.14, eye_y, cx + s * eye_dx + r * 0.14, eye_y],
                   fill=ink, width=ew)
    # 腮红
    for s in (-1, 1):
        bx, by, br = cx + s * r * 0.58, cy + r * 0.22, r * 0.17
        d.ellipse([bx - br, by - br * 0.65, bx + br, by + br * 0.65],
                  fill=(255, 170, 160))
    # 嘴
    my = cy + r * 0.34
    if variant % 3 == 0:
        d.arc([cx - r * 0.24, my - r * 0.18, cx + r * 0.24, my + r * 0.2],
              start=15, end=165, fill=ink, width=ew)
    elif variant % 3 == 1:
        d.pieslice([cx - r * 0.2, my - r * 0.16, cx + r * 0.2, my + r * 0.24],
                   start=0, end=180, fill=(190, 90, 80))
    else:
        d.ellipse([cx - r * 0.09, my - r * 0.06, cx + r * 0.09, my + r * 0.14],
                  fill=(190, 90, 80))


def make_stickers():
    out = os.path.join(RES, "Stickers")
    os.makedirs(out, exist_ok=True)
    for i, text in enumerate(STICKERS, 1):
        rng = random.Random(3000 + i)
        top, bottom = STICKER_BG[i % len(STICKER_BG)]
        img = gradient(720, 720, top, bottom)
        img = add_blobs(img, rng, [(255, 255, 255)], count=7, alpha=52)
        img = add_dots(img, rng, count=90, alpha=52)
        d = ImageDraw.Draw(img)
        draw_face(d, 360, 295, 190, i)
        f = font(116)
        bbox = d.textbbox((0, 0), text, font=f)
        tw = bbox[2] - bbox[0]
        d.rounded_rectangle([360 - tw / 2 - 38, 526, 360 + tw / 2 + 38, 676],
                            radius=34, fill=(255, 255, 255))
        d.text((360 - tw / 2 - bbox[0], 548 - bbox[1]), text, font=f,
               fill=(60, 60, 60))
        img = add_grain(img, amount=0.05)
        img.save(os.path.join(out, f"sticker-{i:02d}.jpg"), quality=92)
    print("stickers done", len(STICKERS))


# ---------------------------------------------------------------- 预设头像
AVATAR_BG = [((120, 214, 168), (46, 204, 140)), ((110, 178, 250), (70, 130, 245)),
             ((255, 170, 205), (255, 120, 180)), ((255, 190, 120), (255, 150, 80)),
             ((170, 150, 245), (130, 105, 235)), ((120, 225, 210), (60, 205, 190)),
             ((255, 222, 110), (255, 195, 60)), ((160, 200, 255), (110, 160, 250))]
HAIR = [(60, 45, 40), (30, 30, 34), (110, 75, 50), (180, 130, 90),
        (90, 90, 100), (140, 70, 60), (50, 60, 90), (200, 170, 130)]
SKIN = [(255, 224, 190), (250, 210, 175), (240, 195, 160), (255, 232, 205)]


def make_avatars():
    out = os.path.join(RES, "Avatars")
    os.makedirs(out, exist_ok=True)
    for i in range(1, 25):
        rng = random.Random(5000 + i)
        top, bottom = AVATAR_BG[i % len(AVATAR_BG)]
        img = gradient(840, 840, top, bottom)
        img = add_blobs(img, rng, [(255, 255, 255)], count=8, alpha=46)
        img = add_dots(img, rng, count=110, alpha=44)
        d = ImageDraw.Draw(img)
        skin = SKIN[i % len(SKIN)]
        hair = HAIR[i % len(HAIR)]
        # 肩膀/衣服
        shirt = AVATAR_BG[(i + 3) % len(AVATAR_BG)][1]
        d.pieslice([420 - 330, 840 - 372, 420 + 330, 840 + 284],
                   start=180, end=360, fill=shirt)
        # 脸
        d.ellipse([420 - 208, 164, 420 + 208, 612], fill=skin)
        # 头发：上半圆 + 两侧（长短交替）
        d.pieslice([420 - 224, 129, 420 + 224, 514], start=180, end=360, fill=hair)
        if i % 2 == 0:
            d.rounded_rectangle([420 - 246, 328, 420 - 175, 700], radius=35, fill=hair)
            d.rounded_rectangle([420 + 175, 328, 420 + 246, 700], radius=35, fill=hair)
        # 五官
        draw_face(d, 420, 394, 164, i, face_fill=skin)
        # 小配饰：星星/花
        if i % 3 == 0:
            cx, cy = 612, 230
            for k in range(5):
                ang = -math.pi / 2 + k * 2 * math.pi / 5
                x, y = cx + 44 * math.cos(ang), cy + 44 * math.sin(ang)
                d.ellipse([x - 20, y - 20, x + 20, y + 20], fill=(255, 150, 190))
            d.ellipse([cx - 18, cy - 18, cx + 18, cy + 18], fill=(255, 220, 90))
        img = add_grain(img, amount=0.05)
        img.save(os.path.join(out, f"avatar-{i:02d}.jpg"), quality=92)
    print("avatars done", 24)


# ---------------------------------------------------------------- 插图
def make_illustrations():
    out = os.path.join(RES, "Illustrations")
    os.makedirs(out, exist_ok=True)
    scenes = [
        ("login-hero", (196, 240, 214), (120, 214, 168)),
        ("empty-chat", (210, 240, 255), (160, 210, 255)),
        ("empty-account", (255, 224, 236), (255, 180, 210)),
        ("group-cover", (226, 216, 255), (170, 150, 245)),
        ("me-cover", (255, 236, 200), (255, 205, 140)),
    ]
    for idx, (name, top, bottom) in enumerate(scenes, 1):
        rng = random.Random(7000 + idx)
        img = gradient(1500, 1125, top, bottom)
        img = add_blobs(img, rng, [(255, 255, 255)], count=12, alpha=56)
        img = add_dots(img, rng, count=220, alpha=48)
        d = ImageDraw.Draw(img)
        # 三个聊天气泡
        bubbles = [(180, 220, 760, 520, (255, 255, 255)),
                   (560, 430, 1220, 720, (149, 236, 105)),
                   (240, 650, 820, 920, (255, 255, 255))]
        for (x0, y0, x1, y1, fill) in bubbles:
            d.rounded_rectangle([x0, y0, x1, y1], radius=70, fill=fill)
            for k in range(3):
                cx = x0 + 120 + k * 110
                cy = (y0 + y1) // 2
                d.ellipse([cx - 30, cy - 30, cx + 30, cy + 30],
                          fill=(7, 193, 96) if fill == (255, 255, 255) else (255, 255, 255))
        draw_face(d, 1120, 250, 130, idx)
        draw_face(d, 300, 880, 100, idx + 1)
        img = add_grain(img, amount=0.06)
        img.save(os.path.join(out, f"{name}.jpg"), quality=92)
    print("illustrations done", len(scenes))


def main():
    make_wallpapers()
    make_stickers()
    make_avatars()
    make_illustrations()
    total = 0
    for dirpath, _dirs, files in os.walk(RES):
        for f in files:
            total += os.path.getsize(os.path.join(dirpath, f))
    print(f"assets total {total / 1024 / 1024:.2f} MB")


if __name__ == "__main__":
    main()
