"""Cuts the real Vande Bharat out of a free photo and turns it into a side view.

Photo: "Mini Vande Bharat Saffron-Grey livery" by Sameer2905, CC BY-SA 4.0
https://commons.wikimedia.org/wiki/File:Mini_Vande_Bharat_Saffron-Grey_livery.jpg

Usage:  python website/art/cut_train.py photo.jpg     -> website/art/scene/train.webp
"""
import sys
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

OUT = Path(__file__).resolve().parents[1] / "art" / "scene" / "train.webp"
PX = 1.4                      # output pixels per scene unit
TOP, BASE = 520, 802          # scene units: top of the picture, and where wheels meet the rail
WIDTH = 2640                  # scene units
SIDE = 216                    # scene units from the roof edge to the rail

src = np.asarray(Image.open(sys.argv[1]).convert("RGB")).astype(np.float32)
H, W = src.shape[:2]

# ---------- Outline, in photo pixels ----------
ROOF = [(1462, 925), (1490, 921), (1500, 903), (1545, 897), (1562, 880), (1600, 863), (1650, 852), (1700, 844), (1790, 845),
        (1900, 830), (2000, 816), (2100, 801), (2520, 733), (2545, 711), (2580, 681), (2700, 669), (2840, 646), (2862, 645),
        (2889, 653), (2885, 636), (2889, 621), (2929, 621), (2934, 636), (2926, 656), (2950, 656), (3012, 650), (3012, 638),
        (3002, 621), (3009, 600), (3045, 599), (3052, 621), (3041, 640), (3047, 646), (3076, 637), (3075, 613), (3082, 610),
        (3078, 592), (3088, 584), (3100, 593), (3124, 589), (3135, 581), (3142, 592), (3135, 609), (3122, 601), (3094, 604),
        (3094, 629), (3130, 623), (3180, 620), (3216, 617), (3213, 607), (3222, 599), (3235, 606), (3262, 604), (3275, 596),
        (3285, 608), (3277, 622), (3262, 614), (3250, 617), (3300, 629), (3350, 656), (3400, 686), (3450, 720), (3500, 753),
        (3520, 766), (3560, 797), (3600, 832), (3640, 872), (3662, 896), (3682, 905), (3702, 936), (3730, 957), (3750, 981),
        (3775, 1012), (3795, 1052), (3806, 1090), (3807, 1120), (3799, 1150), (3784, 1174), (3758, 1194), (3702, 1214),
        (3692, 1262), (3674, 1299), (3620, 1310), (3480, 1319), (3466, 1317), (3406, 1297)]
UNDER = [(3395, 1311), (2850, 1292), (2400, 1269), (1950, 1249), (1660, 1237), (1462, 1229)]   # just above the far rail
WHEELS = [(1675, 1221, 25, 28), (1800, 1224, 26, 31), (2735, 1254, 58, 53), (3085, 1268, 68, 62), (2920, 1262, 50, 35), (3265, 1262, 72, 51)]

mask = np.zeros((H, W), np.uint8)
cv2.fillPoly(mask, [np.array(ROOF + UNDER, np.int32)], 255, cv2.LINE_AA)
wheels = np.zeros((H, W), np.uint8)
for x, y, rx, ry in WHEELS:
    cv2.ellipse(wheels, (x, y), (rx, ry), 0, 0, 360, 255, -1, cv2.LINE_AA)

# Daylight seen between the wheels: sandy or pale ground, only below the floor.
xs = np.arange(W, dtype=np.float32)
base = 1249 + (xs - 1675) * (1330 - 1249) / (3085 - 1675)
yy = np.arange(H, dtype=np.float32)[:, None]
r, g, b = src[..., 0], src[..., 1], src[..., 2]
low = (yy > base - np.interp(xs, [1462, 2500, 3400], [48, 95, 85])) & (xs < 3405)
gap = low & (((r > 118) & (r > b + 10)) | ((r > 128) & (g > 128) & (b > 118) & ((xs < 1880) | (xs > 2090)))) & (wheels < 128)
gap = cv2.morphologyEx(gap.astype(np.uint8) * 255, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
gap = cv2.dilate(gap, np.ones((5, 5), np.uint8))
mask = np.maximum(np.where(gap > 0, 0, mask), wheels)
mask = cv2.GaussianBlur(cv2.erode(mask, np.ones((3, 3), np.uint8)), (0, 0), .9).astype(np.float32)

# ---------- Straighten: every column is scaled so that the side has one height ----------
k = np.polyfit([1520, 1950, 2390, 2690, 2985], [938, 885, 828, 787, 744], 2)
edge = np.polyval(k, np.minimum(xs, 3000)) + np.maximum(xs - 3000, 0) * np.polyval(np.polyder(k), 3000)
size = SIDE * PX / (base - edge)
hold = SIDE * PX / (np.interp(3060, xs, base) - np.interp(3060, xs, edge))
size = np.where(xs > 3060, hold, size)              # keep the nose in its own shape
pos = np.concatenate([[0], np.cumsum(size)[:-1]])   # photo x -> straight x


def straight(x0, x1):
    n = int(np.interp(x1, xs, pos) - np.interp(x0, xs, pos))
    h = int((812 - TOP) * PX)
    mx = np.interp(np.interp(x0, xs, pos) + np.arange(n), pos, xs).astype(np.float32)
    my = np.interp(mx, xs, base) + (np.arange(h)[:, None] - (BASE - TOP) * PX) / np.interp(mx, xs, size)
    mx = np.broadcast_to(mx, my.shape).astype(np.float32)
    rgba = np.dstack([src, mask])
    # Average several samples per pixel so fine detail does not shimmer.
    out = 0
    for dx in (-.33, .33):
        for dy in (-.33, .33):
            out = out + cv2.remap(rgba, mx + dx * 1.2, (my + dy * 1.2).astype(np.float32), cv2.INTER_CUBIC, borderMode=cv2.BORDER_CONSTANT)
    return np.clip(out / 4, 0, 255)


front = straight(1462, 3812)
coach = straight(1462, 2478).copy()
# The coach's right end needs wheels too: reuse its left pair, mirrored.
floor = int((BASE - TOP - SIDE * .305) * PX)
part = int(np.interp(1862, xs, pos) - np.interp(1500, xs, pos))
start = int(np.interp(1500, xs, pos) - np.interp(1462, xs, pos))
coach[floor:, -part - start:-start] = coach[floor:, start:start + part][:, ::-1]

canvas = np.zeros((front.shape[0], int(WIDTH * PX), 4), np.float32)
x = canvas.shape[1]
for piece in [front] + [coach] * 5:
    x -= piece.shape[1] - (0 if x == canvas.shape[1] else 4)  # overlap hides the joint
    a, cut = max(x, 0), max(-x, 0)
    if cut < piece.shape[1]:
        part_ = piece[:, cut:]
        old = canvas[:, a:a + part_.shape[1]]
        keep = np.maximum(part_[..., 3:], old[..., 3:])
        old[..., :3] = np.where(part_[..., 3:] >= old[..., 3:], part_[..., :3], old[..., :3])
        old[..., 3:] = keep
    if x <= 0:
        break

# The train was in shade: lift the shadows and warm the orange a little.
rgb = canvas[..., :3] / 255
rgb = np.clip(rgb, 0, 1) ** .86
grey = rgb.mean(2, keepdims=True)
rgb = np.clip(grey + (rgb - grey) * 1.22, 0, 1)
canvas[..., :3] = rgb * 255
# Soft shadow on the track.
shade = np.zeros(canvas.shape[:2], np.float32)
cv2.rectangle(shade, (0, int((788 - TOP) * PX)), (int((WIDTH - 150) * PX), int((806 - TOP) * PX)), 175, -1)
shade = cv2.GaussianBlur(shade, (0, 0), 7 * PX)
al = canvas[..., 3:] / 255
sh = shade[..., None] / 255 * (1 - al)
full = al + sh
canvas[..., :3] = canvas[..., :3] * al / np.maximum(full, 1e-4)
canvas[..., 3:] = full * 255
OUT.parent.mkdir(parents=True, exist_ok=True)
Image.fromarray(canvas.astype(np.uint8), "RGBA").save(OUT, quality=86, method=6)
print(OUT.name, canvas.shape[1], "x", canvas.shape[0], OUT.stat().st_size // 1024, "KB")
