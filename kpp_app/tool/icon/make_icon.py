#!/usr/bin/env python3
"""生成 KPP 驾考 App 的图标：tool/icon/icon.png（1024 见方的底图）和 ios/Runner/Assets.xcassets/AppIcon.appiconset/ 里的各个尺寸。

图标的原稿是 tool/icon/icon.svg（和网页的 web/public/icon.svg 同一张「L 牌」，底铺满整个方块）。改了原稿以后重新跑一遍：

    pip install pillow                 # 另外要 rsvg-convert（macOS：brew install librsvg；Debian / Ubuntu：apt install librsvg2-bin）
    python3 tool/icon/make_icon.py

只想把现成的 icon.png 重新切成各个尺寸（不用 rsvg-convert）：python3 tool/icon/make_icon.py --resize-only
"""
import argparse
import json
import pathlib
import subprocess

from PIL import Image

HERE = pathlib.Path(__file__).resolve().parent
APP = HERE.parent.parent
SOURCE = HERE / "icon.svg"
MASTER = HERE / "icon.png"
ICONSET = APP / "ios/Runner/Assets.xcassets/AppIcon.appiconset"

SIDE = 1024  # 图标边长


def render() -> Image.Image:
    """把 icon.svg 画成 1024 见方、不带透明通道的图（App Store 不收带透明通道的图标）。"""
    png = subprocess.run(
        ["rsvg-convert", "-w", str(SIDE), "-h", str(SIDE), str(SOURCE)],
        check=True, capture_output=True,
    ).stdout
    tmp = HERE / ".icon.tmp.png"
    tmp.write_bytes(png)
    try:
        im = Image.open(tmp).convert("RGBA")
        flat = Image.new("RGB", im.size, (0x0B, 0x0A, 0x10))
        flat.paste(im, mask=im.getchannel("A"))
    finally:
        tmp.unlink()
    return flat


def resize(master: Image.Image) -> int:
    """按 Contents.json 里列的尺寸切图，返回切了几个文件。"""
    done = set()
    for im in json.loads((ICONSET / "Contents.json").read_text())["images"]:
        px = round(float(im["size"].split("x")[0]) * int(im["scale"].rstrip("x")))
        if im["filename"] not in done:
            master.resize((px, px), Image.LANCZOS).save(ICONSET / im["filename"])
            done.add(im["filename"])
    return len(done)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--resize-only", action="store_true", help="不重新画，只把现成的 icon.png 切成各个尺寸")
    args = ap.parse_args()
    if args.resize_only:
        master = Image.open(MASTER).convert("RGB")
    else:
        master = render()
        master.save(MASTER)
    print(f"icon.png {master.size}，切了 {resize(master)} 个尺寸到 {ICONSET.relative_to(APP)}")


if __name__ == "__main__":
    main()
