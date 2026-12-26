#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成 App 图标（1024x1024）：键盘按键阵列 + 拼音蓝渐变"""
from PIL import Image, ImageDraw

S = 1024
img = Image.new("RGB", (S, S), (12, 100, 240))

# 竖向渐变
top = (56, 132, 255)
bottom = (22, 78, 200)
for y in range(S):
    t = y / (S - 1)
    r = int(top[0] * (1 - t) + bottom[0] * t)
    g = int(top[1] * (1 - t) + bottom[1] * t)
    b = int(top[2] * (1 - t) + bottom[2] * t)
    ImageDraw.Draw(img).line([(0, y), (S, y)], fill=(r, g, b))

d = ImageDraw.Draw(img)

# 键盘底板
pad = 120
board = [pad, 300, S - pad, S - 250]
d.rounded_rectangle(board, radius=70, fill=(255, 255, 255, 255))

# 三排按键
x0, y0, x1, y1 = board
inner = 34
cols = 5
rows = 3
gap = 18
kw = (x1 - x0 - inner * 2 - gap * (cols - 1)) / cols
kh = (y1 - y0 - inner * 2 - gap * (rows - 1)) / rows
for r in range(rows):
    for c in range(cols):
        if r == 2 and c in (0, 4):
            continue  # 空格行留白
        bx = x0 + inner + c * (kw + gap)
        by = y0 + inner + r * (kh + gap)
        color = (12, 100, 240) if (r == 1 and c == 2) else (214, 226, 245)
        d.rounded_rectangle([bx, by, bx + kw, by + kh], radius=16, fill=color)

# 字母点缀：顶部三条拼音声调线
for i, (yy, w) in enumerate([(170, 300), (230, 220)]):
    d.rounded_rectangle([S / 2 - w / 2, yy, S / 2 + w / 2, yy + 22], radius=11,
                        fill=(255, 255, 255, 255))

img.save("/home/user/Doubao/chats/38413157171294757/PinyinBoard/App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")
print("icon written")
