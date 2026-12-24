#!/usr/bin/env python3
"""Draws the app's icon: two panels of light meeting at a fold.   make_icon.py OUT.png"""
import sys
import numpy as np
from PIL import Image
n = 1024; y, x = np.mgrid[0:n, 0:n] / n
img = np.zeros((n, n, 3)); img[:] = np.array([.03, .035, .07]) * (1 + .8 * (1 - y))[..., None]
def panel(img, x0, x1, skew, top_colour, low_colour, right):
    u = np.clip((x - x0) / (x1 - x0), 0, 1); near = 1 - u if right else u      # 1 at the fold
    a = np.clip(np.minimum(x - x0, x1 - x) * n / 1.5, 0, 1); top = .24 + skew * (1 - near); low = .76 - skew * (1 - near)
    a = a * np.clip(np.minimum(y - top, low - y) * n / 1.5, 0, 1); t = np.clip((y - top) / (low - top), 0, 1)[..., None]
    glow = near[..., None] ** 1.6; c = (np.array(top_colour) * (1 - t) + np.array(low_colour) * t) * (.5 + .7 * glow) + glow ** 4 * .3
    return img * (1 - a[..., None]) + c * a[..., None]
img += np.exp(-((x - .5) / .05) ** 2 - ((y - .5) / .34) ** 2)[..., None] * np.array([.5, .42, .35])
img = panel(img, .15, .49, .075, [1., .42, .30], [.72, .16, .52], False); img = panel(img, .51, .85, .075, [.28, .72, 1.], [.24, .26, .86], True)
Image.fromarray((np.clip(img, 0, 1) ** (1 / 1.1) * 255).astype("u1")).save(sys.argv[1])
