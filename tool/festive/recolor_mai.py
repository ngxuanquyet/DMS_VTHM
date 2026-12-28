"""Đổi màu khung hình cành đào (hồng) thành cành mai (vàng): python3 recolor_mai.py <thư mục đào> <thư mục mai>. Cần Pillow + numpy."""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

src, dst = map(Path, sys.argv[1:3])
for f in sorted(src.glob("*.png")):
    im = Image.open(f).convert("RGBA")
    alpha = np.array(im)[..., 3]
    hsv = np.array(im.convert("RGB").convert("HSV")).astype(float)
    h, s, v = hsv[..., 0] * 360 / 255, hsv[..., 1] / 255, hsv[..., 2] / 255
    # Chỉ cánh hoa: sắc hồng, nhạt và sáng — cành nâu đỏ và đèn lồng đậm màu hơn nên giữ nguyên.
    petal = ((h > 305) | (h < 8)) & (s < 0.56) & (v > 0.55)
    hsv[..., 0] = np.where(petal, 47 * 255 / 360, hsv[..., 0])
    hsv[..., 1] = np.where(petal, np.clip(0.42 + s * 1.25, 0, 0.95) * 255, hsv[..., 1])
    rgb = np.array(Image.fromarray(hsv.astype("uint8"), "HSV").convert("RGB"))
    Image.fromarray(np.dstack([rgb, alpha]), "RGBA").save(dst / f.name)
