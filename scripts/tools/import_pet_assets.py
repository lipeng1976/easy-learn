# -*- coding: utf-8 -*-
"""萌宠素材导入脚本（app-rule.md §7.2）。

源目录 D:/easy_learn_home/pet/<萌宠名>/：
  - <萌宠名>.png            主立绘（与 app 现有透明底版同构 → 原图另存，app 用现有版）
  - 表情.png（安睡/委屈/…） 抠白底 → 1024² RGBA 透明底 → staging/<萌宠名>/
  - 毛茸茸.png              同主立绘处理（原图另存）
  - pet_maolingwei_ice.png / outfit_*.png  已在 staging 侧 → 原样移动
  - skill/*.mp4             **本脚本不处理**，见下

输出（2026-12-27 起不再进 APK，048）：
  D:/easy_learn_home/tmp/pet_assets_staging/<萌宠名>/<中文名>.png
  → 再跑 `npm run upload:pet-assets` 把 staging 图片与 pet-catalog.json 推到服务端，
    客户端按资源键惰性下载并缓存在本机。

技能视频不走 assets —— 它存服务端（`db/migrations/047_pet_skill_video.sql`），
由 `backend/data-service/scripts/upload-pet-skill-videos.mjs` 直接从
`D:/easy_learn_home/pet/<萌宠名>/skill/` 读源上传，**不再打进 APK**。
本脚本只负责图片；`VIDEO_MAP` 保留在下方，作为「源中文名 ↔ ASCII 名」的
**唯一映射真值**（Node 上传脚本会解析它，见那份文件的 readVideoMap）。

抠底改法（2026-12-27，修萌小妞头像「被压扁」）：
  BG_BLUR=2.0 高斯模糊图上找近白背景连通域（跨过噪点缝隙），
  再按原图亮度 BG_FEATHER=6 羽化恢复漏进连通域的浅色角色像素
  （浅粉裤子/白色高光），最后 fit_1024 按 alpha>=64 实体框等比放大居中。
  直接复用方式：
  1) 整目录导入：python scripts/tools/import_pet_assets.py
  2) 单张抠底：python scripts/tools/import_pet_assets.py --single <源png> [--out <目标png>]
     省略 --out 时按源目录的宠物名自动落到 staging/<宠物名>/<文件名>
  3) 比例自检：python scripts/tools/import_pet_assets.py --check
     校验所有透明底 PNG 的主体占比，防止「抠瘦/压扁」回归（与
     frontend/test/pet_portrait_proportion_test.dart 同口径）
  以上均可加 --dry-run 只打印不写入。
"""
from __future__ import annotations

import os
import shutil
import sys
from collections import deque
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
SRC = Path("D:/easy_learn_home/pet")
ASSETS = ROOT / "frontend" / "assets"
# 2026-12-27：图片全部上服务端（048），抠底结果落到 staging 而不是 APK。
IMAGES = Path("D:/easy_learn_home/tmp/pet_assets_staging")

# 与 app 现有资产同构（同一构图、透明底 1024²）的源图：主立绘 + 毛茸茸。
# app 侧已有对应透明底文件，源图只作原图留档，不参与抠底。
RAW_ONLY = {"猫玲薇.png", "猫小九.png", "毛茸茸.png"}

# 源图里已经存在的 app 侧资产（字节一致），原样移动、不处理。
ALREADY_APP = {"pet_maolingwei_ice.png", "outfit_redpom.png", "outfit_wintercape.png"}

# 技能视频：源中文名 → ASCII 文件名，按宠物分组。
# ⚠️ 这张表**不在本脚本里被用到**（视频不再进 assets，见文件头），
# 但它是「源中文名 ↔ ASCII 名」的唯一真值：
# `backend/data-service/scripts/upload-pet-skill-videos.mjs` 会正则解析它。
# 加一条视频就要三处同时加：这张表、`pet_skill_video_source.dart` 的 kSkillVideos、
# `src/routes/pet.js` 的 SKILL_VIDEOS。
VIDEO_MAP = {
    "猫玲薇": {
        "冰结界.mp4": "skill_ice_barrier.mp4",
        "冰莲环爆.mp4": "skill_ice_lotus_burst.mp4",
        "冰雪斩.mp4": "skill_ice_sword.mp4",
        "霜龙穿刺.mp4": "skill_frost_pierce.mp4",
        "龙牙碎星.mp4": "skill_dragon_fang.mp4",
    },
    "猫小九": {
        "猫小九_冰狐虚影.mp4": "skill_ice_fox_shadow.mp4",
        "猫小九_霜天星陨.mp4": "skill_frost_starfall.mp4",
    },
    "萌小妞": {
        "星光蓄力.mp4": "skill_starlight_charge.mp4",
        "爱心光波.mp4": "skill_heart_wave.mp4",
    },
    "蛋小粉": {
        "爆炸箭.mp4": "skill_explosive_arrow.mp4",
        "飓风之力.mp4": "skill_hurricane_power.mp4",
    },
}

# 表情图底部投影处理：内容底界以下（默认 88% 高度起）的灰白像素按高度 ramp 降饱和。
SHADOW_FRAC = 0.88
SHADOW_LO, SHADOW_HI = 200, 246
SHADOW_RAMP = 0.10

# 抠底参数：源图背景是带轻微噪点的近白（245~255），直接按单像素阈值
# BG_TOL=235 做连通域 flood-fill 会从噪点缝隙漏进角色的浅色衣服/裤子
# （萌小妞浅粉裤子 min≈222、白色高光 min≈250），把四肢整片吃掉，
# 导致立绘只剩中间一条、看起来「左右被压扁」。
# 做法：在轻度模糊图上判定背景连通域（跨过噪点缝隙），再按原图亮度
# 恢复被误判进来的浅色角色像素（羽化过渡），保留浅粉/白色衣物原比例。
BG_TOL = 240
BG_BLUR = 2.0
BG_FEATHER = 6


def flood_fill_alpha(
    im: Image.Image,
    tol: int = BG_TOL,
    blur: float = BG_BLUR,
    feather: int = BG_FEATHER,
) -> Image.Image:
    """从四边 flood-fill 近白背景置透明，并恢复被连通域误吃的浅色角色像素。

    参数都可单张覆盖，便于新素材背景色不同时直接复用：
      tol     近白阈值（源图背景 245~255，240 可跨过噪点又不吃浅粉衣物）
      blur    判定连通域前的高斯半径（抹平噪点缝隙）
      feather 浅色角色像素的羽化恢复宽度（min(rgb) 在 [tol-feather, tol) 渐变）
    """
    from PIL import ImageFilter

    rgb = im.convert("RGB")
    blurred = rgb.filter(ImageFilter.GaussianBlur(blur)) if blur > 0 else rgb
    w, h = rgb.size
    bp = blurred.load()
    pp = rgb.load()
    seen = bytearray(w * h)
    q = deque()

    def is_bg(x: int, y: int) -> bool:
        r, g, b = bp[x, y]
        return r >= tol and g >= tol and b >= tol

    for x in range(w):
        for y in (0, h - 1):
            if is_bg(x, y):
                q.append((x, y))
    for y in range(h):
        for x in (0, w - 1):
            if is_bg(x, y):
                q.append((x, y))
    while q:
        x, y = q.popleft()
        idx = y * w + x
        if seen[idx]:
            continue
        seen[idx] = 1
        if not is_bg(x, y):
            continue
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nx, ny = x + dx, y + dy
            if 0 <= nx < w and 0 <= ny < h and not seen[ny * w + nx]:
                q.append((nx, ny))
    rgba = rgb.convert("RGBA")
    ap = rgba.load()
    for y in range(h):
        row = y * w
        for x in range(w):
            if seen[row + x]:
                r, g, b = pp[x, y]
                m = min(r, g, b)
                alpha = 0 if m >= tol else max(0, min(255, int(255 * (tol - m) / feather)))
                ap[x, y] = (r, g, b, alpha)
    return rgba


def desat_shadow(rgba: Image.Image) -> Image.Image:
    """底部投影灰化：SHADOW_FRAC 以下、亮度 [LO,HI] 的像素按高度 ramp 降饱和。"""
    rgba = rgba.copy()
    w, h = rgba.size
    px = rgba.load()
    ramp_px = max(1, int(h * SHADOW_RAMP))
    start = int(h * SHADOW_FRAC)
    for y in range(start, h):
        t = min(1.0, (y - start) / ramp_px)
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            v = min(r, g, b)
            if SHADOW_LO <= v <= SHADOW_HI:
                gray = (r + g + b) // 3
                px[x, y] = (
                    int(r + (gray - r) * t),
                    int(g + (gray - g) * t),
                    int(b + (gray - b) * t),
                    a,
                )
    return rgba


SOLID_ALPHA = 64  # 实体包围盒阈值（忽略羽化散点）
SOLID_PAD_FRAC = 0.015  # 实体框外扩比例（保留柔和边缘）
# 比例自检口径（与 frontend/test/pet_portrait_proportion_test.dart 一致）
MIN_FILL_W = 0.30
MIN_FILL_H = 0.75
MAX_ASPECT = 1.20


def solid_bbox(rgba: Image.Image, threshold: int = SOLID_ALPHA):
    """按 alpha>=threshold 取主体包围盒，避免羽化散点把画布撑大。"""
    alpha = rgba.getchannel("A")
    solid = alpha.point(lambda v: 255 if v >= threshold else 0)
    return solid.getbbox() or alpha.getbbox()


def fit_1024(
    rgba: Image.Image,
    margin_frac: float = 0.03,
    solid_min: int = SOLID_ALPHA,
) -> Image.Image:
    """按主体 bbox 等比缩放并居中到 1024×1024（留 3% 边距），与现有资产构图一致。

    用 alpha>=64 的「实体」包围盒而非 alpha>0：羽化抠底会在背景上留下极淡
    的零散像素，若按 alpha>0 定框会把画布撑大，主体反而被缩得偏小。
    实体框外扩 1.5% 保留柔和边缘，再等比缩放，保证不拉伸、不压扁、尽量放大。
    """
    bbox = solid_bbox(rgba, solid_min)
    if bbox is None:
        return rgba.resize((1024, 1024))
    x0, y0, x1, y1 = bbox
    pad = int(1024 * SOLID_PAD_FRAC)
    x0, y0 = max(0, x0 - pad), max(0, y0 - pad)
    x1, y1 = min(rgba.width, x1 + pad), min(rgba.height, y1 + pad)
    crop = rgba.crop((x0, y0, x1, y1))
    cw, ch = crop.size
    target = int(1024 * (1 - 2 * margin_frac))
    scale = min(target / cw, target / ch)
    nw, nh = max(1, int(cw * scale)), max(1, int(ch * scale))
    im = crop.resize((nw, nh), Image.LANCZOS)
    out = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    out.paste(im, ((1024 - nw) // 2, (1024 - nh) // 2), im)
    return out


def cutout_pet_png(
    src: Path,
    *,
    tol: int = BG_TOL,
    blur: float = BG_BLUR,
    feather: int = BG_FEATHER,
    margin_frac: float = 0.03,
) -> Image.Image:
    """单张白底萌宠 PNG → 1024² 透明底立绘（抠底 + 投影灰化 + 等比放大）。

    新素材背景色不同，只需传 tol/blur/feather 覆盖默认值，不必改脚本主体。
    """
    rgba = flood_fill_alpha(Image.open(src), tol=tol, blur=blur, feather=feather)
    return fit_1024(desat_shadow(rgba), margin_frac=margin_frac)


def _show_dst(dst: Path) -> str:
    try:
        return str(dst.relative_to(ASSETS))
    except ValueError:
        return str(dst)


JPG_EXTS = {".jpg", ".jpeg"}


def _png_dst(dst: Path) -> Path:
    """服务端 pet_asset 只收 PNG：jpg/jpeg 源统一落成同名 .png。"""
    return dst.with_suffix(".png") if dst.suffix.lower() in JPG_EXTS else dst


def process_image(src: Path, dst: Path, dry: bool, *, cutout: dict | None = None) -> str:
    """按源文件名分派处理方式，返回动作描述。"""
    name = src.name
    dst = _png_dst(dst)
    dst.parent.mkdir(parents=True, exist_ok=True)
    if name in ALREADY_APP or name in RAW_ONLY:
        # 原样拷贝（不处理）
        if not dry:
            shutil.copy2(src, dst)
        return f"copy  {name} -> {_show_dst(dst)}"
    # 表情/主立绘（含 jpg 源）：抠底 + 投影灰化 + fit 1024
    rgba = cutout_pet_png(src, **(cutout or {}))
    if not dry:
        rgba.save(dst)
    bb = solid_bbox(rgba)
    fill_w = (bb[2] - bb[0]) / rgba.width
    fill_h = (bb[3] - bb[1]) / rgba.height
    return (f"process {name} -> {_show_dst(dst)}  ({rgba.size}) "
            f"fill={fill_w:.2f}x{fill_h:.2f}")


# 仅本脚本抠底产出的表情/主立绘参与比例自检；其余为 app 侧既有资产或拆件部件，
# 构图口径不同（如猫玲薇换装四角带装饰、pet_parts 是局部裁片）。
CHECK_EXCLUDE = (
    RAW_ONLY
    | ALREADY_APP
    | {
        "pet_maolingwei.png",
        "pet_maolingwei_ice.png",
        "pet_maolingwei_sad.png",
        "outfit_icebracelet.png",
        "pet_maoxiaojiu.png",
        "pet_maoxiaojiu_maorongrong.png",
    }
)


def check_proportions() -> int:
    """校验本脚本抠底产出的透明底 PNG 主体比例，防「抠瘦/压扁」回归。"""
    problems: list[str] = []
    checked = 0
    for pet_dir in sorted(IMAGES.iterdir()):
        if not pet_dir.is_dir() or pet_dir.name == "pet_parts":
            continue
        for f in sorted(pet_dir.glob("*.png")):
            if f.name in CHECK_EXCLUDE:
                continue
            im = Image.open(f)
            if im.mode != "RGBA":
                continue
            alpha = im.getchannel("A")
            transparent = sum(alpha.histogram()[:10]) / (im.width * im.height)
            if transparent < 0.10:
                continue  # 不抠底的原图（如猫小九主立绘）
            bb = solid_bbox(im)
            if bb is None:
                problems.append(f"{f.relative_to(ASSETS)}: 全透明")
                continue
            w, h = im.size
            fw, fh = (bb[2] - bb[0]) / w, (bb[3] - bb[1]) / h
            aspect = (bb[2] - bb[0]) / (bb[3] - bb[1])
            corners = [alpha.getpixel(p) for p in ((0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1))]
            # 横躺姿（如「安睡」）按最大边占满、短边不塌来判；竖站姿沿用高度/宽度口径。
            if fw > fh:
                bad = max(fw, fh) < MIN_FILL_H or min(fw, fh) < 0.45
            else:
                bad = fw < MIN_FILL_W or fh < MIN_FILL_H or aspect > MAX_ASPECT
            if bad or any(corners):
                problems.append(
                    f"{f.relative_to(ASSETS)}: fill={fw:.2f}x{fh:.2f} "
                    f"aspect={aspect:.2f} corners={corners}"
                )
            checked += 1
    if problems:
        print(f"比例自检失败（{len(problems)}/{checked} 异常）：")
        for p in problems:
            print("  " + p)
        return 1
    print(f"比例自检通过：{checked} 张透明底 PNG 主体完整、未压扁、四角透明")
    return 0


def _arg_value(flag: str) -> str | None:
    if flag in sys.argv:
        i = sys.argv.index(flag)
        if i + 1 < len(sys.argv):
            return sys.argv[i + 1]
    return None


def main() -> None:
    dry = "--dry-run" in sys.argv
    if "--check" in sys.argv:
        sys.exit(check_proportions())

    single = _arg_value("--single")
    if single:
        src = Path(single).resolve()
        if not src.is_file():
            print(f"源图不存在: {src}")
            sys.exit(1)
        out = _arg_value("--out")
        if out:
            dst = Path(out).resolve()
        else:
            # 源目录结构 D:/easy_learn_home/pet/<宠物名>/... → staging/<宠物名>/<文件名>
            pet = src.parent.name if SRC in src.parents else None
            if pet is None:
                print("无法从源路径推断宠物名，请显式传 --out <目标png>")
                sys.exit(1)
            dst = IMAGES / pet / src.name
        print(process_image(src, dst, dry))
        print("（dry-run，未写入）" if dry else "（已写入）")
        return

    if not SRC.is_dir():
        print(f"源目录不存在: {SRC}")
        sys.exit(1)
    actions: list[str] = []
    for pet_dir in sorted(SRC.iterdir()):
        if not pet_dir.is_dir():
            continue
        pet = pet_dir.name
        for f in sorted(pet_dir.iterdir()):
            if not f.is_file():
                continue
            if f.suffix.lower() == ".png" or f.suffix.lower() in JPG_EXTS:
                actions.append(process_image(f, IMAGES / pet / f.name, dry))
        # 技能视频：本脚本不碰（存服务端，由 upload-pet-skill-videos.mjs 处理）。
        # 这里只报一句「有几段视频待上传」，让导入的人知道还差一步。
        skill_dir = pet_dir / "skill"
        if skill_dir.is_dir():
            vmap = VIDEO_MAP.get(pet, {})
            videos = [f for f in sorted(skill_dir.iterdir())
                      if f.is_file() and f.suffix.lower() == ".mp4"]
            unregistered = [f.name for f in videos if f.name not in vmap]
            actions.append(
                f"note  {pet}/skill/ 有 {len(videos)} 段视频（{len(videos) - len(unregistered)} 条已登记映射）"
                f"→ 待 npm run upload:pet-videos 上传"
            )
            for name in unregistered:
                actions.append(f"SKIP  {pet}/skill/{name}（未登记映射）")
    for a in actions:
        print(a)
    print(f"\n共 {len(actions)} 项" + ("（dry-run，未写入）" if dry else "（已写入）"))


if __name__ == "__main__":
    main()