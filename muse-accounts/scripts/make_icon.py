#!/usr/bin/env python3
"""叠号Muse 图标 + 启动图：照二版预览深色青蓝液态玻璃风。

- 图标：#050a14 深蓝渐变底 + 两个交叠发光光球（青 #22d3ee / 蓝 #3b82f6）
  + 玻璃高光 + 边缘 rim 光，全出血无透明角，全尺寸写入 AppIcon.appiconset。
- 启动图：透明底（光晕融进 LaunchBackground 深色）+ 居中双光球 + 「叠号Muse」，
  256/512/768 三档写入 LaunchImage.imageset；同时把 LaunchBackground 改成 #050a14，
  与图标底色一致，UILaunchScreen 居中显示时无色块接缝。

纯 PIL 实现（CI 只装 pillow，不能依赖 numpy）：径向渐变用同心椭圆逐层
叠加（圆心向左上高光点偏移），发光/落影/高光用椭圆层 + 高斯模糊合成，
背景与暗角用小尺寸模板逐像素生成后放大。2 倍超采样后 LANCZOS 缩小。
字体按候选表逐个试（macOS PingFang / Linux Noto 等），全缺失时降级为
PIL 内置字体只画「Muse」，不崩。
"""
import json
import math
import os
import random

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "MuseAccounts", "Assets.xcassets")
ICON = os.path.join(ASSETS, "AppIcon.appiconset")
LAUNCH = os.path.join(ASSETS, "LaunchImage.imageset")
LAUNCH_BG = os.path.join(ASSETS, "LaunchBackground.colorset")
SIZES = [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024]

# 二版预览配色
DEEP = (5, 10, 20)          # #050a14
CYAN = (34, 211, 238)       # #22d3ee
BLUE = (59, 130, 246)       # #3b82f6


def hex2rgb(h):
    return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))


def color_at(stops, t):
    """stops: [(pos, rgb), ...]，按 t 线性插值返回 rgb 元组。"""
    if t <= stops[0][0]:
        return stops[0][1]
    if t >= stops[-1][0]:
        return stops[-1][1]
    for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
        if p0 <= t <= p1:
            f = (t - p0) / max(p1 - p0, 1e-9)
            return tuple(round(c0[j] + (c1[j] - c0[j]) * f) for j in range(3))
    return stops[-1][1]


def scale_alpha(img, factor):
    """把 RGBA 图的 alpha 整体乘 factor，返回新图。"""
    if factor >= 1.0:
        return img
    out = img.copy()
    out.putalpha(out.getchannel("A").point(lambda v: int(v * factor)))
    return out


def ellipse_layer(size, cx, cy, rx, ry, color, alpha=255):
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(layer).ellipse(
        [cx - rx, cy - ry, cx + rx, cy + ry], fill=color + (alpha,))
    return layer


def blurred_ellipse(base, cx, cy, rx, ry, color, alpha, blur):
    """柔和椭圆光晕/落影：实心椭圆高斯模糊后叠到 base 上。"""
    size = base.size[0]
    layer = ellipse_layer(size, cx, cy, rx, ry, color, alpha)
    if blur > 0:
        layer = layer.filter(ImageFilter.GaussianBlur(blur))
    base.alpha_composite(layer)


def orb_mask(size, cx, cy, r):
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).ellipse([cx - r, cy - r, cx + r, cy + r], fill=255)
    return mask


def clip_to(layer, mask):
    """把 RGBA 层的 alpha 与 mask 相乘（裁进光球内）。"""
    layer.putalpha(ImageChops.multiply(layer.getchannel("A"), mask))
    return layer


def orb(base, cx, cy, r, stops, rim_color, glow_color, shadow=True):
    """一颗液态玻璃光球：外发光 + 径向渐变球体 + rim 光 + 高光。返回球体 mask。"""
    size = base.size[0]
    mask = orb_mask(size, cx, cy, r)

    # 外发光（两层柔和晕开，近层更亮）
    blurred_ellipse(base, cx, cy, r * 1.55, r * 1.55, glow_color, 70, r * 0.38)
    blurred_ellipse(base, cx, cy, r * 1.18, r * 1.18, glow_color, 80, r * 0.16)

    # 落影：球下方偏右的暗影，给交叠的层次感（只在不透明底上明显）
    if shadow:
        blurred_ellipse(base, cx + 0.10 * r, cy + 0.22 * r,
                        r * 0.92, r * 0.92, (0, 0, 0), 56, r * 0.30)

    # 球体：同心椭圆由外向内叠，圆心从球心渐移到左上高光点，
    # 颜色由深边渐到亮芯，等效径向渐变。
    hx, hy = cx - 0.38 * r, cy - 0.42 * r
    body = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    bd = ImageDraw.Draw(body)
    steps = 96
    for i in range(steps, 0, -1):
        f = i / steps                       # 1=最外圈，→0=亮芯
        rr = r * f
        ccx = hx + (cx - hx) * f
        ccy = hy + (cy - hy) * f
        col = color_at(stops, 0.06 + 0.90 * (f ** 1.15))
        bd.ellipse([ccx - rr, ccy - rr, ccx + rr, ccy + rr],
                   fill=col + (255,))
    clip_to(body, mask)
    base.alpha_composite(scale_alpha(body, 0.96))

    # rim 光：边缘一圈亮边 + 底部反光弧，模糊后裁进球内
    rim = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rim)
    inset = r * 0.02
    rd.ellipse([cx - r + inset, cy - r + inset, cx + r - inset, cy + r - inset],
               outline=rim_color + (150,), width=max(2, int(r * 0.045)))
    # 底部反光（PIL 角度从 3 点钟顺时针，20°~160° 为下半圈）
    rd.arc([cx - r + inset, cy - r + inset, cx + r - inset, cy + r - inset],
           start=25, end=155, fill=rim_color + (170,),
           width=max(2, int(r * 0.07)))
    # 左上 rim 更强
    rd.arc([cx - r + inset, cy - r + inset, cx + r - inset, cy + r - inset],
           start=170, end=285, fill=(255, 255, 255, 140),
           width=max(2, int(r * 0.04)))
    rim = rim.filter(ImageFilter.GaussianBlur(r * 0.025))
    base.alpha_composite(clip_to(rim, mask))

    # 玻璃高光：左上大片柔光 + 一个小亮点
    spec = ellipse_layer(size, hx, hy, r * 0.52, r * 0.34, (255, 255, 255), 97)
    spec = spec.filter(ImageFilter.GaussianBlur(r * 0.20))
    base.alpha_composite(clip_to(spec, mask))
    dot = ellipse_layer(size, cx - 0.44 * r, cy - 0.50 * r,
                        r * 0.07, r * 0.07, (255, 255, 255), 215)
    dot = dot.filter(ImageFilter.GaussianBlur(r * 0.03))
    base.alpha_composite(clip_to(dot, mask))
    return mask


CYAN_STOPS = [(0.0, hex2rgb("#ecfeff")), (0.22, hex2rgb("#a5f3fc")),
              (0.48, hex2rgb("#22d3ee")), (0.78, hex2rgb("#0891b2")),
              (1.0, hex2rgb("#155e75"))]
BLUE_STOPS = [(0.0, hex2rgb("#eff6ff")), (0.22, hex2rgb("#bfdbfe")),
              (0.48, hex2rgb("#3b82f6")), (0.78, hex2rgb("#1d4ed8")),
              (1.0, hex2rgb("#1e3a8a"))]


def orb_pair(base, c1, c2, r, shadow=True):
    """双光球交叠：蓝球在后（右下），青球在前（左上），交叠区提亮。"""
    m_back = orb(base, c2[0], c2[1], r, BLUE_STOPS, hex2rgb("#93c5fd"),
                 hex2rgb("#2563eb"), shadow=shadow)
    m_front = orb(base, c1[0], c1[1], r, CYAN_STOPS, hex2rgb("#a5f3fc"),
                  hex2rgb("#06b6d4"), shadow=shadow)
    # 交叠区提亮：两 mask 相乘得交集，模糊后叠一层浅青
    overlap = ImageChops.multiply(m_back, m_front)
    overlap = overlap.filter(ImageFilter.GaussianBlur(r * 0.06))
    glow = Image.new("RGBA", base.size, hex2rgb("#67e8f9") + (0,))
    glow.putalpha(overlap.point(lambda v: int(v * 0.20)))
    base.alpha_composite(glow)
    # 交叠后把前球的高光亮点再补一层，免得被提亮层冲淡
    size = base.size[0]
    dot = ellipse_layer(size, c1[0] - 0.44 * r, c1[1] - 0.50 * r,
                        r * 0.07, r * 0.07, (255, 255, 255), 140)
    dot = dot.filter(ImageFilter.GaussianBlur(r * 0.03))
    base.alpha_composite(clip_to(dot, m_front))


def gradient_background(size):
    """深蓝对角渐变底：256 小模板逐像素算好再放大（平滑无色带）。"""
    stops = [(0.0, hex2rgb("#0b1e3d")), (0.45, hex2rgb("#050a14")),
             (1.0, hex2rgb("#03060d"))]
    n = 256
    small = Image.new("RGB", (n, n))
    px = small.load()
    for y in range(n):
        for x in range(n):
            px[x, y] = color_at(stops, (x * 0.35 + y * 0.65) / (n - 1))
    return small.resize((size, size), Image.BILINEAR).convert("RGBA")


def vignette(base):
    """暗角收边：256 模板算径向 alpha，放大后叠黑。"""
    size = base.size[0]
    n = 256
    small = Image.new("L", (n, n), 0)
    px = small.load()
    for y in range(n):
        for x in range(n):
            d = math.hypot(x / n - 0.5, y / n - 0.5) * 1.42
            t = min(max((d - 0.55) / (1.05 - 0.55), 0.0), 1.0)
            px[x, y] = int(255 * 0.35 * t * t * (3 - 2 * t))
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    layer.putalpha(small.resize((size, size), Image.BILINEAR))
    base.alpha_composite(layer)


def icon_master(size=2048):
    """1024 坐标系画，size 为实际像素（默认 2 倍超采样）。"""
    k = size / 1024
    img = gradient_background(size)
    # 顶部一层淡淡的环境光
    blurred_ellipse(img, size / 2, -size * 0.15, size * 0.75, size * 0.45,
                    hex2rgb("#0ea5e9"), 26, size * 0.18)

    # 稀疏小星点（确定性种子，克制不抢主体）
    rng = random.Random(7)
    stars = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sd = ImageDraw.Draw(stars)
    for _ in range(90):
        x, y = rng.uniform(0, size), rng.uniform(0, size)
        if 120 * k < x < 904 * k and 140 * k < y < 884 * k:
            continue  # 主体区不撒
        a = int(rng.uniform(0.25, 0.8) * 255 * 0.8)
        rad = max(1.2 * k, rng.uniform(1.0, 2.2) * k)
        sd.ellipse([x - rad, y - rad, x + rad, y + rad],
                   fill=(217, 242, 255, a))
    img.alpha_composite(stars.filter(ImageFilter.GaussianBlur(1.2 * k)))

    orb_pair(img, (395 * k, 425 * k), (629 * k, 599 * k), 238 * k)

    # 右上小四芒星点缀：横竖两条细椭圆交叉 + 中心亮点
    sx, sy, sr = 812 * k, 228 * k, 34 * k
    spark = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    spd = ImageDraw.Draw(spark)
    col = hex2rgb("#cffafe") + (217,)
    spd.ellipse([sx - 0.16 * sr, sy - sr, sx + 0.16 * sr, sy + sr], fill=col)
    spd.ellipse([sx - sr, sy - 0.16 * sr, sx + sr, sy + 0.16 * sr], fill=col)
    spd.ellipse([sx - 0.14 * sr, sy - 0.14 * sr,
                 sx + 0.14 * sr, sy + 0.14 * sr], fill=(255, 255, 255, 255))
    img.alpha_composite(spark.filter(ImageFilter.GaussianBlur(2.5 * k)))

    vignette(img)
    return img.convert("RGB").resize((1024, 1024), Image.LANCZOS)


# (路径, ttc 索引, 是否含中文字形)；macOS CI 命中 PingFang，本机命中 Noto。
FONT_CANDIDATES = [
    ("/System/Library/Fonts/PingFang.ttc", 0, True),
    ("/System/Library/Fonts/Hiragino Sans GB.ttc", 0, True),
    ("/System/Library/Fonts/STHeiti Medium.ttc", 0, True),
    ("/System/Library/Fonts/Supplemental/Arial Unicode.ttf", 0, True),
    ("/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc", 2, True),  # SC
    ("/usr/share/fonts/truetype/noto/NotoSansCJK-Bold.ttc", 2, True),
    ("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 0, False),
    ("/System/Library/Fonts/Supplemental/Arial Bold.ttf", 0, False),
]


def load_font(px):
    """返回 (font, 是否含中文)。候选全缺失/加载失败时降级 PIL 内置字体。"""
    for path, idx, has_cjk in FONT_CANDIDATES:
        if not os.path.exists(path):
            continue
        try:
            return ImageFont.truetype(path, px, index=idx), has_cjk
        except Exception:
            continue
    try:
        return ImageFont.load_default(size=px), False
    except TypeError:  # 老版 Pillow 的 load_default 不收 size
        return ImageFont.load_default(), False


def launch_master(size=1536):
    """768 坐标系画（2 倍超采样），透明底：光球居中偏上 + 「叠号Muse」。"""
    k = size / 768
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    orb_pair(img, (322 * k, 268 * k), (446 * k, 392 * k), 126 * k, shadow=False)

    # 字样：白→浅青横向渐变 + 青色柔光；无中文字体时只画 Muse，不出豆腐块
    font, has_cjk = load_font(int(66 * k))
    text = "叠号Muse" if has_cjk else "Muse"
    mask = Image.new("L", (size, size), 0)
    md = ImageDraw.Draw(mask)
    bbox = md.textbbox((0, 0), text, font=font)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    tx, ty = (size - tw) / 2 - bbox[0], 566 * k - bbox[1]
    md.text((tx, ty), text, font=font, fill=255)

    glow = mask.filter(ImageFilter.GaussianBlur(14 * k))
    glow_img = Image.new("RGBA", (size, size), CYAN + (0,))
    glow_img.putalpha(glow.point(lambda v: int(v * 0.45)))
    img.alpha_composite(glow_img)

    # 横向渐变字：256x1 渐变条拉伸成整图，再套文字 mask
    left, right = (234, 246, 255), (125, 211, 252)
    strip = Image.new("RGB", (256, 1))
    sp = strip.load()
    for x in range(256):
        f = x / 255
        sp[x, 0] = tuple(round(left[j] + (right[j] - left[j]) * f)
                         for j in range(3))
    grad = strip.resize((size, size), Image.BILINEAR).convert("RGBA")
    grad.putalpha(mask)
    img.alpha_composite(grad)

    # 字下细渐变线
    d = ImageDraw.Draw(img, "RGBA")
    lw, ly = 64 * k, 566 * k + th + 34 * k
    for i in range(int(lw * 2)):
        f = i / (lw * 2)
        alpha = int(200 * (1 - abs(f - 0.5) * 2))
        col = tuple(int(left[j] + (right[j] - left[j]) * f) for j in range(3))
        x = size / 2 - lw + i
        d.line([(x, ly), (x, ly + 3 * k)], fill=col + (alpha,))
    return img.resize((768, 768), Image.LANCZOS)


def write_launch_bg():
    """LaunchBackground 改成 #050a14，与图标底/透明启动图配套。"""
    os.makedirs(LAUNCH_BG, exist_ok=True)
    data = {"colors": [{"color": {"color-space": "srgb", "components": {
        "alpha": "1.000",
        "red": f"{DEEP[0] / 255:.3f}", "green": f"{DEEP[1] / 255:.3f}",
        "blue": f"{DEEP[2] / 255:.3f}"}}, "idiom": "universal"}],
        "info": {"author": "xcode", "version": 1}}
    with open(os.path.join(LAUNCH_BG, "Contents.json"), "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")


def main():
    os.makedirs(ICON, exist_ok=True)
    os.makedirs(LAUNCH, exist_ok=True)
    m = icon_master()
    for sz in SIZES:
        m.resize((sz, sz), Image.LANCZOS).save(os.path.join(ICON, f"AppIcon-{sz}.png"))
    lm = launch_master()
    for name, sz in [("LaunchImage.png", 256), ("LaunchImage@2x.png", 512),
                     ("LaunchImage@3x.png", 768)]:
        lm.resize((sz, sz), Image.LANCZOS).save(os.path.join(LAUNCH, name))
    write_launch_bg()
    print("icon+launch done; icon corners", m.getpixel((0, 0)), m.getpixel((1023, 1023)),
          "; launch corner alpha", lm.getpixel((0, 0))[3])


if __name__ == "__main__":
    main()
    # Generate loose Artwork PNGs BEFORE xcodegen runs (workflow runs this
    # script first), so the folder reference actually includes them.
    import subprocess, sys, runpy
    try:
        import numpy  # noqa
    except ImportError:
        subprocess.check_call([sys.executable, "-m", "pip", "install", "--quiet",
                               "--break-system-packages", "numpy"])
    runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)), "make_assets.py"),
                   run_name="__main__")
