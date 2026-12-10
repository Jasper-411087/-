"""把黑底的 Boss 圖（K1~K3.jpeg）去背成透明 PNG（K1_cut.png ...）。

做法：從圖片四邊開始，把「和外框連在一起的暗色區域」視為背景 → 透明；
Boss 身上的暗部因為不和外框相連，會被保留。邊緣再做一點羽化。
用法：python3 tools/cut_boss.py
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

DIR = Path(__file__).resolve().parent.parent / "assets" / "images"
DARK = 30     # 最亮色版 < 此值視為暗（背景候選）
SIZE = 640    # 輸出邊長


def cut(src: Path, dst: Path) -> None:
    im = Image.open(src).convert("RGB")
    rgb = np.asarray(im).astype(np.int16)
    dark = rgb.max(axis=2) < DARK
    mask = Image.fromarray(np.where(dark, 255, 0).astype(np.uint8)).copy()  # copy：避免共用唯讀緩衝區
    w, h = mask.size
    for x in range(0, w, 4):  # 從四邊的暗點往內填色
        for y in (0, h - 1):
            if mask.getpixel((x, y)) == 255:
                ImageDraw.floodfill(mask, (x, y), 128)
    for y in range(0, h, 4):
        for x in (0, w - 1):
            if mask.getpixel((x, y)) == 255:
                ImageDraw.floodfill(mask, (x, y), 128)
    bg = np.asarray(mask) == 128
    alpha = Image.fromarray(np.where(bg, 0, 255).astype(np.uint8))
    alpha = alpha.filter(ImageFilter.MinFilter(3)).filter(ImageFilter.GaussianBlur(2))
    out = im.copy()
    out.putalpha(alpha)
    out = out.resize((SIZE, SIZE), Image.LANCZOS)
    out.save(dst)
    print(dst.name, f"背景 {bg.mean() * 100:.0f}%")


if __name__ == "__main__":
    for i in (1, 2, 3):
        cut(DIR / f"K{i}.jpeg", DIR / f"K{i}_cut.png")
