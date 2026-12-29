#!/usr/bin/env python3
"""把基础立绘 pet_maolingwei.png 拆成可动部件（A 方案「拆件绑骨」原型）。

来源：frontend/assets/images/猫玲薇/猫玲薇.png（1024×1024，RGBA）
产出：frontend/assets/images/pet_parts/pet_avatar_*.png

图层（自下而上）：
  ribbon_l / ribbon_r  两条披风飘带（绕顶端支点摆动）
  body                 身体（去掉头与飘带后的底图）
  head                 头部底板（去眼并补肤色；**保留原耳**作底）
  eye_l / eye_r        双眼（眨眼时沿 Y 压缩）
  ear_l / ear_r        双耳（边缘羽化的叠加层，绕耳根小幅摆动；底下的原耳兜底，避免转动露出透明洞）

几何常量与 lib/pet/avatar/pet_avatar_parts.dart 一一对应，改这里要同步改那边。
重跑本脚本即可还原素材（纯确定性处理，不依赖网络）。

用法：
  python3 scripts/tools/split_pet_avatar.py
  python3 scripts/tools/split_pet_avatar.py --check   # 额外校验静止态重组误差
"""
from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]  # easy-learn 仓库根
FRONTEND = ROOT / "frontend"
SRC = FRONTEND / "assets/images/猫玲薇/猫玲薇.png"
OUT = FRONTEND / "assets/images/pet_parts"

CANVAS = 1024

HEAD_BBOX = (340, 0, 700, 322)
EAR_L_BBOX = (384, 4, 474, 122)
EAR_R_BBOX = (552, 4, 648, 122)

# 眼睛：中心 + 椭圆半径（掩膜与头部底板补肤色共用）
EYE_L_CENTER = (480, 202)
EYE_R_CENTER = (552, 202)
EYE_RX, EYE_RY = 35, 25
EYE_L_BBOX = (444, 174, 516, 230)
EYE_R_BBOX = (516, 174, 588, 230)
SKIN_FILL = (247, 233, 227)

# 披风飘带多边形（1024 画布坐标；顶部 636 避开裙摆下沿）
RIBBON_L_POLY = [
    (374, 636), (436, 636), (432, 660), (423, 700), (412, 740), (398, 780),
    (391, 808), (386, 842), (362, 866), (300, 885), (265, 912), (248, 906),
    (250, 875), (266, 858), (272, 835), (295, 800), (305, 780), (326, 740),
    (346, 700), (368, 660),
]
RIBBON_R_POLY = [(1030 - x, y) for (x, y) in RIBBON_L_POLY]


def _poly_bbox(poly):
    xs = [p[0] for p in poly]
    ys = [p[1] for p in poly]
    return min(xs), min(ys), max(xs) + 1, max(ys) + 1


RIBBON_L_BBOX = _poly_bbox(RIBBON_L_POLY)
RIBBON_R_BBOX = _poly_bbox(RIBBON_R_POLY)


def poly_mask(poly, blur=1.5):
    m = Image.new("L", (CANVAS, CANVAS), 0)
    ImageDraw.Draw(m).polygon(poly, fill=255)
    if blur:
        m = m.filter(ImageFilter.GaussianBlur(blur))
    return m


def rect_mask(bbox, blur=1.2):
    m = Image.new("L", (CANVAS, CANVAS), 0)
    ImageDraw.Draw(m).rectangle([bbox[0], bbox[1], bbox[2] - 1, bbox[3] - 1], fill=255)
    if blur:
        m = m.filter(ImageFilter.GaussianBlur(blur))
    return m


def ellipse_mask(center, rx, ry, blur=2.5):
    m = Image.new("L", (CANVAS, CANVAS), 0)
    cx, cy = center
    ImageDraw.Draw(m).ellipse([cx - rx, cy - ry, cx + rx, cy + ry], fill=255)
    if blur:
        m = m.filter(ImageFilter.GaussianBlur(blur))
    return m


def mul_mask(img, mask):
    """RGBA 图像乘上 L 掩膜（乘到 alpha 通道）。"""
    r, g, b, a = img.split()
    a = ImageChops.multiply(a, mask)
    return Image.merge("RGBA", (r, g, b, a))


def subtract_mask(img, mask):
    """从 RGBA 的 alpha 里减去掩膜。"""
    r, g, b, a = img.split()
    a = ImageChops.multiply(a, ImageChops.invert(mask))
    return Image.merge("RGBA", (r, g, b, a))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="校验静止态重组与原图误差")
    args = ap.parse_args()

    OUT.mkdir(parents=True, exist_ok=True)
    src = Image.open(SRC).convert("RGBA")
    assert src.size == (CANVAS, CANVAS), src.size

    # ── 1. 飘带层：原图 × 多边形掩膜 ──
    rl_mask = poly_mask(RIBBON_L_POLY)
    rr_mask = poly_mask(RIBBON_R_POLY)
    ribbon_l = mul_mask(src, rl_mask).crop(RIBBON_L_BBOX)
    ribbon_r = mul_mask(src, rr_mask).crop(RIBBON_R_BBOX)
    ribbon_l.save(OUT / "pet_avatar_ribbon_l.png", optimize=True)
    ribbon_r.save(OUT / "pet_avatar_ribbon_r.png", optimize=True)

    # ── 2. 身体层：挖掉头区与两条飘带 ──
    body = subtract_mask(src, rect_mask(HEAD_BBOX, blur=0))
    body = subtract_mask(body, rl_mask)
    body = subtract_mask(body, rr_mask)
    # 身体内容包围盒（头区之下、去掉飘带后）
    a = body.getchannel("A")
    px = a.load()
    minx, miny, maxx, maxy = CANVAS, CANVAS, -1, -1
    for y in range(HEAD_BBOX[3], CANVAS):
        for x in range(CANVAS):
            if px[x, y] > 8:
                if x < minx: minx = x
                if x > maxx: maxx = x
                if y < miny: miny = y
                if y > maxy: maxy = y
    body_bbox = (max(0, minx - 4), max(0, miny - 4), min(CANVAS, maxx + 5), min(CANVAS, maxy + 5))
    body.crop(body_bbox).save(OUT / "pet_avatar_body.png", optimize=True)

    # ── 3. 头部底板：去眼并补肤色（耳朵保留作底，耳层叠加在其上） ──
    head = src.crop(HEAD_BBOX)
    # 去眼：椭圆肤色补丁
    for center in (EYE_L_CENTER, EYE_R_CENTER):
        em = ellipse_mask(center, EYE_RX, EYE_RY, blur=3.0).crop(HEAD_BBOX)
        patch = Image.new("RGBA", head.size, SKIN_FILL + (255,))
        head = Image.composite(patch, head, em)
    head.save(OUT / "pet_avatar_head.png", optimize=True)

    # ── 4. 眼睛层：原图 × 椭圆掩膜 ──
    eye_l = mul_mask(src, ellipse_mask(EYE_L_CENTER, 33, 23, blur=2.0)).crop(EYE_L_BBOX)
    eye_r = mul_mask(src, ellipse_mask(EYE_R_CENTER, 33, 23, blur=2.0)).crop(EYE_R_BBOX)
    eye_l.save(OUT / "pet_avatar_eye_l.png", optimize=True)
    eye_r.save(OUT / "pet_avatar_eye_r.png", optimize=True)

    # ── 5. 耳朵层：原图裁切 + 四周羽化（叠加在保留原耳的头上，转动时没有透明洞） ──
    for name, bbox in (("ear_l", EAR_L_BBOX), ("ear_r", EAR_R_BBOX)):
        crop = src.crop(bbox)
        w, h = crop.size
        f = 8
        m = Image.new("L", (w, h), 0)
        ImageDraw.Draw(m).rectangle([f, f, w - 1 - f, h - 1 - f], fill=255)
        m = m.filter(ImageFilter.GaussianBlur(f / 2.2))
        r, g, b, al = crop.split()
        Image.merge("RGBA", (r, g, b, ImageChops.multiply(al, m))).save(
            OUT / f"pet_avatar_{name}.png", optimize=True)

    print("body_bbox =", body_bbox)
    print("ribbon_l_bbox =", RIBBON_L_BBOX)
    print("ribbon_r_bbox =", RIBBON_R_BBOX)
    for f in sorted(OUT.glob("*.png")):
        print(f"{f.name}: {f.stat().st_size} bytes")

    if args.check:
        # 静止态重组：飘带 → 身体 → 头 → 眼 → 耳，与原图逐像素比
        comp = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
        comp.alpha_composite(ribbon_l, (RIBBON_L_BBOX[0], RIBBON_L_BBOX[1]))
        comp.alpha_composite(ribbon_r, (RIBBON_R_BBOX[0], RIBBON_R_BBOX[1]))
        comp.alpha_composite(body.crop(body_bbox), (body_bbox[0], body_bbox[1]))
        comp.alpha_composite(head, (HEAD_BBOX[0], HEAD_BBOX[1]))
        comp.alpha_composite(eye_l, (EYE_L_BBOX[0], EYE_L_BBOX[1]))
        comp.alpha_composite(eye_r, (EYE_R_BBOX[0], EYE_R_BBOX[1]))
        comp.alpha_composite(Image.open(OUT / "pet_avatar_ear_l.png").convert("RGBA"), (EAR_L_BBOX[0], EAR_L_BBOX[1]))
        comp.alpha_composite(Image.open(OUT / "pet_avatar_ear_r.png").convert("RGBA"), (EAR_R_BBOX[0], EAR_R_BBOX[1]))
        diff = ImageChops.difference(comp, src)
        extrema = diff.getextrema()
        max_per_channel = [e[1] for e in extrema]
        print("rest-pose recompose max channel diff =", max_per_channel)


if __name__ == "__main__":
    main()
