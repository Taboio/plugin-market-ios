#!/usr/bin/env python3
"""插件市场图标：蓝紫渐变 + 白色四宫格拼图块，生成全部尺寸。

另外在打包流水线运行时生成真实离线资源到 PluginMarket/Resources/：
  cat-<category>.jpg   31 个分类配图   1320x880 JPEG q85
  rec-<name>.jpg       推荐技能配图     1320x880 JPEG q85
  icon-<name>.jpg      全部技能图标     192x192  JPEG q80
  details.json         全部 901 技能 SKILL.md 全文（离线完整内容）
Resources 不进仓库，由 CI 每次打包时现生成（本地实跑后应删掉）。
预翻译中文全文 PluginMarket/details-zh.json 不归本脚本生成/清理，
由 XcodeGen sources 随 PluginMarket/ 一起打包。
只依赖 Pillow + 标准库；配色/纹理由名字哈希做确定性种子，同一技能每次生成一致。
"""
import colorsys
import glob
import hashlib
import json
import os
import random
import subprocess
import tempfile
import urllib.request
from concurrent.futures import ThreadPoolExecutor

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASE = os.path.join(ROOT, "PluginMarket",
                    "Assets.xcassets", "AppIcon.appiconset")
RESOURCES = os.path.join(ROOT, "PluginMarket", "Resources")
SIZES = [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024]

# ---------------------------------------------------------------- 图标/启动图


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


def make_icons():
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


def make_launch():
    """启动图：透明底白色四宫格图标，居中显示在蓝底上。"""
    out = os.path.join(ROOT, "PluginMarket",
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


# ---------------------------------------------------------------- 离线资源

# 字体候选：CI 是 macos runner（PingFang），本地 Linux 用 Noto CJK。
FONT_CANDIDATES = [
    "/System/Library/Fonts/PingFang.ttc",
    "/System/Library/Fonts/Hiragino Sans GB.ttc",
    "/System/Library/Fonts/STHeiti Medium.ttc",
    "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
    "/Library/Fonts/Arial Unicode.ttf",
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc",
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
]
_font_path = next((p for p in FONT_CANDIDATES if os.path.exists(p)), None)
_font_cache = {}


def font(size):
    if size not in _font_cache:
        try:
            _font_cache[size] = (ImageFont.truetype(_font_path, size)
                                 if _font_path else ImageFont.load_default(size))
        except Exception:
            _font_cache[size] = ImageFont.load_default()
    return _font_cache[size]


def rng_for(key):
    seed = int.from_bytes(hashlib.sha256(key.encode("utf-8")).digest()[:8], "big")
    return random.Random(seed)


def hsl(h, light, sat):
    r, g, b = colorsys.hls_to_rgb(h % 1.0, light, sat)
    return (int(r * 255), int(g * 255), int(b * 255))


_HUES = [0.58, 0.72, 0.82, 0.95, 0.02, 0.08, 0.38, 0.48, 0.63, 0.90]


def palette(rng):
    """确定性配色：深色底保证白字可读，色相从精选色板由种子决定（避泥黄色）。"""
    hue = rng.choice(_HUES) + rng.uniform(-0.03, 0.03)
    shift = rng.uniform(0.05, 0.16) * rng.choice([1, -1])
    c1 = hsl(hue, rng.uniform(0.26, 0.34), rng.uniform(0.55, 0.75))
    c2 = hsl(hue + shift, rng.uniform(0.42, 0.52), rng.uniform(0.60, 0.80))
    glow = hsl(hue - shift * 0.7, 0.62, 0.85)
    accent = hsl(hue + 0.5, 0.68, 0.80)  # 近互补色做小点缀
    return c1, c2, glow, accent


def diagonal_gradient(w, h, c1, c2):
    """小图算对角渐变再放大，平滑且快（不用逐像素大图循环）。"""
    sw, sh = 96, max(8, int(96 * h / w))
    small = Image.new("RGB", (sw, sh))
    px = small.load()
    for y in range(sh):
        for x in range(sw):
            t = (x / sw * 0.65 + y / sh * 0.35)
            px[x, y] = tuple(int(c1[i] + (c2[i] - c1[i]) * t) for i in range(3))
    return small.resize((w, h), Image.BILINEAR)


def add_glow(img, rng, glow, accent):
    """几团高斯模糊光晕 + 右侧同心圆环/点阵装饰。"""
    w, h = img.size
    sw, sh = w // 4, h // 4
    overlay = Image.new("RGBA", (sw, sh), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    for _ in range(4):
        cx, cy = rng.uniform(0.45, 1.05) * sw, rng.uniform(-0.1, 0.95) * sh
        r = rng.uniform(0.22, 0.48) * sw
        col = glow if rng.random() < 0.75 else accent
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=col + (rng.randint(55, 105),))
    overlay = overlay.filter(ImageFilter.GaussianBlur(sw * 0.09))
    overlay = overlay.resize((w, h), Image.BILINEAR)
    img = Image.alpha_composite(img.convert("RGBA"), overlay)

    deco = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(deco)
    cx, cy = rng.uniform(0.78, 0.95) * w, rng.uniform(0.18, 0.45) * h
    for i in range(5):
        r = (0.10 + i * 0.075) * w
        d.ellipse([cx - r, cy - r, cx + r, cy + r],
                  outline=(255, 255, 255, 34 - i * 5), width=max(2, w // 500))
    # 左下点阵
    step = max(28, w // 34)
    for row in range(6):
        for col in range(10):
            x, y = w * 0.055 + col * step, h * 0.80 + row * step * 0.72
            if x < w * 0.42 and y < h * 0.98:
                d.ellipse([x, y, x + 5, y + 5], fill=(255, 255, 255, 42))
    # 斜细线
    for i in range(4):
        x0 = w * (0.58 + i * 0.11)
        d.line([x0, h, x0 + w * 0.30, 0], fill=(255, 255, 255, 16),
               width=max(2, w // 600))
    return Image.alpha_composite(img, deco)


def add_grain(img, sigma=20, strength=0.46):
    """细腻颗粒纹理：噪声正负偏差分别以白/黑低透明叠加，不洗掉底色。"""
    noise = Image.effect_noise(img.size, sigma)
    white_a = noise.point(lambda v: int(max(0, v - 128) * strength))
    black_a = noise.point(lambda v: int(max(0, 128 - v) * strength))
    base = img.convert("RGBA")
    for rgb, alpha in [((255, 255, 255), white_a), ((0, 0, 0), black_a)]:
        layer = Image.new("RGBA", img.size, rgb + (0,))
        layer.putalpha(alpha)
        base = Image.alpha_composite(base, layer)
    return base


def add_vignette(img):
    w, h = img.size
    mask = Image.new("L", (160, max(8, int(160 * h / w))), 0)
    d = ImageDraw.Draw(mask)
    d.ellipse([-mask.width * 0.25, -mask.height * 0.35,
               mask.width * 1.25, mask.height * 1.35], fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(28)).resize((w, h), Image.BILINEAR)
    dark = ImageChops.invert(mask).point(lambda v: v // 4)
    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    layer.putalpha(dark)
    return Image.alpha_composite(img.convert("RGBA"), layer)


def text_w(draw, text, fnt):
    box = draw.textbbox((0, 0), text, font=fnt)
    return box[2] - box[0]


def fit_font(draw, text, max_w, start, minimum=40):
    size = start
    while size > minimum and text_w(draw, text, font(size)) > max_w:
        size -= 8
    return font(size), size


def draw_tracked(draw, xy, text, fnt, fill, tracking=6):
    x, y = xy
    for ch in text:
        draw.text((x, y), ch, font=fnt, fill=fill)
        x += text_w(draw, ch, fnt) + tracking
    return x


def cover_image(key, title, subtitle, watermark, title_start=196):
    """1200x800 配图：渐变光晕 + 纹理 + 大字标题 + 水印字。"""
    w, h = 1320, 880
    rng = rng_for(key)
    c1, c2, glow, accent = palette(rng)
    img = diagonal_gradient(w, h, c1, c2)
    img = add_glow(img, rng, glow, accent)
    img = add_vignette(img)
    img = add_grain(img)
    # 右侧水印大字（独立图层低透明合成）
    if watermark:
        layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        ld = ImageDraw.Draw(layer)
        wf = font(600)
        box = ld.textbbox((0, 0), watermark, font=wf)
        ld.text((w - (box[2] - box[0]) - 40 - box[0],
                 h // 2 - (box[3] - box[1]) // 2 - box[1]),
                watermark, font=wf, fill=(255, 255, 255, 34))
        img = Image.alpha_composite(img, layer)
    d = ImageDraw.Draw(img, "RGBA")

    lines = title.split("\n")
    fnt, size = font(title_start), title_start
    for line in lines:
        fnt, size = fit_font(d, line, 930, size)
    line_h = int(size * 1.18)
    block_h = line_h * len(lines)
    y = (h - block_h) // 2 - 30
    # 点缀色短横线
    d.rounded_rectangle([96, y - 50, 96 + 80, y - 38], radius=7,
                        fill=accent + (255,))
    for line in lines:
        d.text((98, y + 4), line, font=fnt, fill=(0, 0, 0, 90))   # 阴影
        d.text((94, y), line, font=fnt, fill=(255, 255, 255, 255))
        y += line_h
    draw_tracked(d, (98, y + 30), subtitle, font(34),
                 (255, 255, 255, 205), tracking=5)
    return img.convert("RGB")


_TITLE_WORDS = {"ai": "AI", "pdf": "PDF", "html": "HTML", "3d": "3D",
                "ffmpeg": "FFmpeg", "swiftui": "SwiftUI", "swift": "Swift",
                "github": "GitHub", "vpn": "VPN", "paas": "PaaS",
                "ios": "iOS", "api": "API", "ui": "UI", "ux": "UX"}


def pretty_name(name):
    return " ".join(_TITLE_WORDS.get(p.lower(), p.capitalize())
                    for p in name.split("-"))


def wrap_title(name):
    """技能名拆成最多两行大字。"""
    words = pretty_name(name).split()
    if len(words) <= 2:
        return "\n".join(words)
    mid = (len(words) + 1) // 2
    return " ".join(words[:mid]) + "\n" + " ".join(words[mid:])


def initial_of(name):
    for ch in name:
        if ch.isalnum():
            return ch.upper()
    return "?"


def icon_image(name):
    """160x160 技能图标：渐变 + 光晕 + 首字母。"""
    size = 192
    rng = rng_for("icon:" + name)
    c1, c2, glow, accent = palette(rng)
    img = diagonal_gradient(size, size, c1, c2)
    overlay = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    cx, cy = rng.uniform(0.55, 1.0) * size, rng.uniform(0.0, 0.45) * size
    r = rng.uniform(0.45, 0.75) * size
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=glow + (95,))
    d.ellipse([size * 0.62, size * 0.62, size * 1.35, size * 1.35],
              outline=(255, 255, 255, 46), width=3)
    overlay = overlay.filter(ImageFilter.GaussianBlur(16))
    img = Image.alpha_composite(img.convert("RGBA"), overlay)
    img = add_grain(img, sigma=18, strength=0.45)
    d = ImageDraw.Draw(img, "RGBA")
    letter = initial_of(name)
    fnt = font(88)
    box = d.textbbox((0, 0), letter, font=fnt)
    x = (size - (box[2] - box[0])) // 2 - box[0]
    y = (size - (box[3] - box[1])) // 2 - box[1] - 6
    d.text((x + 2, y + 3), letter, font=fnt, fill=(0, 0, 0, 80))
    d.text((x, y), letter, font=fnt, fill=(255, 255, 255, 255))
    d.rounded_rectangle([size // 2 - 22, size - 34, size // 2 + 22, size - 26],
                        radius=4, fill=accent + (255,))
    return img.convert("RGB")


def fetch_detail(name, fallback):
    url = ("https://raw.githubusercontent.com/aicodedecode/"
           f"awesome-muse-skills/main/skills/{name}/SKILL.md")
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "PluginMarket-build"})
        with urllib.request.urlopen(req, timeout=6) as resp:
            text = resp.read(512 * 1024).decode("utf-8", "replace").strip()
        return name, text if text else fallback, bool(text)
    except Exception:
        return name, fallback, False


def make_resources():
    with open(os.path.join(ROOT, "data", "manifest.json"), encoding="utf-8") as f:
        manifest = json.load(f)
    with open(os.path.join(ROOT, "data", "skills.json"), encoding="utf-8") as f:
        skills = json.load(f)
    categories = manifest.get("categories", {})       # {slug: 中文名}
    recommended = manifest.get("recommended", [])     # [技能名]
    by_name = {s["name"]: s for s in skills}
    cat_count = {}
    for s in skills:
        cat_count[s.get("category", "")] = cat_count.get(s.get("category", ""), 0) + 1

    os.makedirs(RESOURCES, exist_ok=True)
    # 清理只删 Resources/ 内的生成物。预翻译中文全文 details-zh.json 放在
    # PluginMarket/ 下（不在 Resources/），由 XcodeGen sources 直接打包进 App，
    # 这里绝不能删它，也不用复制进 Resources（会重复打包一份）。
    for stale in (glob.glob(os.path.join(RESOURCES, "cat-*.jpg"))
                  + glob.glob(os.path.join(RESOURCES, "rec-*.jpg"))
                  + glob.glob(os.path.join(RESOURCES, "icon-*.jpg"))
                  + [os.path.join(RESOURCES, "details.json")]):
        if os.path.exists(stale):
            os.remove(stale)
    zh_path = os.path.join(ROOT, "PluginMarket", "details-zh.json")
    print("details-zh.json bundled" if os.path.exists(zh_path)
          else "details-zh.json missing (detail falls back to original/API)")

    for slug, zh in categories.items():
        subtitle = f"{slug.upper()} · {cat_count.get(slug, 0)} 个技能"
        img = cover_image("cat:" + slug, zh, subtitle, zh[:1])
        img.save(os.path.join(RESOURCES, f"cat-{slug}.jpg"),
                 "JPEG", quality=85, optimize=True)
    print("category covers done", len(categories))

    for name in recommended:
        skill = by_name.get(name, {})
        zh = categories.get(skill.get("category", ""), "")
        subtitle = f"{zh} · {name}".strip(" ·")
        img = cover_image("rec:" + name, wrap_title(name), subtitle,
                          initial_of(name), title_start=150)
        img.save(os.path.join(RESOURCES, f"rec-{name}.jpg"),
                 "JPEG", quality=85, optimize=True)
    print("recommended covers done", len(recommended))

    for skill in skills:
        name = skill["name"]
        icon_image(name).save(os.path.join(RESOURCES, f"icon-{name}.jpg"),
                              "JPEG", quality=80, optimize=True)
    print("skill icons done", len(skills))

    # 全部技能全文：优先浅克隆上游仓库一次拿齐，失败再逐个抓 raw
    details = {}
    try:
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run(
                ["git", "clone", "--depth", "1", "--filter=blob:none",
                 "--sparse", "https://github.com/aicodedecode/awesome-muse-skills.git",
                 os.path.join(tmp, "repo")],
                check=True, timeout=300, capture_output=True)
            subprocess.run(
                ["git", "-C", os.path.join(tmp, "repo"),
                 "sparse-checkout", "set", "skills"],
                check=True, timeout=300, capture_output=True)
            for skill in skills:
                path = os.path.join(tmp, "repo", "skills", skill["name"], "SKILL.md")
                if os.path.exists(path):
                    with open(path, encoding="utf-8", errors="replace") as f:
                        text = f.read().strip()
                    if text:
                        details[skill["name"]] = text
        print(f"details cloned {len(details)}/{len(skills)}")
    except Exception as e:
        print("details clone failed, fallback fetch:", e)
    missing = [s["name"] for s in skills if s["name"] not in details]
    for _attempt in range(2):
        if not missing:
            break
        failed = []
        with ThreadPoolExecutor(max_workers=16) as pool:
            for name, text, ok in pool.map(
                    lambda n: fetch_detail(n, by_name.get(n, {}).get("description") or n),
                    missing):
                if ok:
                    details[name] = text
                else:
                    failed.append(name)
        missing = failed
    for skill in skills:
        details.setdefault(skill["name"], skill.get("description") or skill["name"])
    details = {s["name"]: details[s["name"]] for s in skills}
    with open(os.path.join(RESOURCES, "details.json"), "w", encoding="utf-8") as f:
        json.dump(details, f, ensure_ascii=False, separators=(",", ":"))
    print(f"details done {len(details)} (missing full text {len(missing)}: {missing[:10]})")

    total, counts = 0, {}
    for path in glob.glob(os.path.join(RESOURCES, "*")):
        if os.path.isfile(path):
            total += os.path.getsize(path)
            kind = os.path.basename(path).split("-")[0].split(".")[0]
            counts[kind] = counts.get(kind, 0) + 1
    print(f"resources total {total / 1024 / 1024:.2f} MB, "
          f"{sum(counts.values())} files {counts}")


def main():
    make_icons()
    make_resources()


if __name__ == "__main__":
    main()

make_launch()
