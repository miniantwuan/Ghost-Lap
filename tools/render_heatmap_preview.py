#!/usr/bin/env python3
"""Render a preview of Ghost Lap's summary heat map (palette, OKLab lerp,
100 m smoothing, 5th–95th percentile scale, dark casing, selected-stretch outline).

Not used by the app. Run:

    /tmp/hm-venv/bin/python tools/render_heatmap_preview.py

Writes /workspace/feedback/heatmap-preview.png (not committed).
"""
from __future__ import annotations

import math
import os
import sys

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
from matplotlib.collections import LineCollection
from matplotlib.colors import LinearSegmentedColormap
from matplotlib.lines import Line2D
from matplotlib.patches import FancyBboxPatch

# Must stay in sync with SpeedHeatmap.rampHexes / slowestStopHex.
SLOWEST_STOP_HEX = 0xE8501E
RAMP_HEXES = [
    SLOWEST_STOP_HEX,  # #E8501E deep red-orange (slow); not police #FF5C73 / #B82433
    0xF18C14,  # orange
    0xF5D220,  # yellow
    0x3DCC3A,  # green (mid)
    0x1ACFCF,  # cyan
    0x2B6FFF,  # blue (fast)
]
ROLLING_WINDOW_M = 100.0
MEDIAN_WINDOW = 3
METERS_PER_MILE = 1609.344
BG = "#1f3a2a"
CASING = (0, 0, 0, 0.70)
HALO = (1, 1, 1, 0.42)
DIM = 0.38
OUT = "/workspace/feedback/heatmap-preview.png"


def hex_to_rgb(h: int) -> tuple[float, float, float]:
    return ((h >> 16) & 0xFF) / 255.0, ((h >> 8) & 0xFF) / 255.0, (h & 0xFF) / 255.0


def linearize(c: float) -> float:
    x = min(1, max(0, c))
    return x / 12.92 if x <= 0.0404482362771082 else ((x + 0.055) / 1.055) ** 2.4


def delinearize(c: float) -> float:
    x = min(1, max(0, c))
    if x <= 0.0031308:
        return 12.92 * x
    return min(1, max(0, 1.055 * (x ** (1.0 / 2.4)) - 0.055))


def rgb_to_oklab(r: float, g: float, b: float) -> tuple[float, float, float]:
    lr, lg, lb = linearize(r), linearize(g), linearize(b)
    l = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb
    m = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb
    s = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb
    l_, m_, s_ = np.cbrt(l), np.cbrt(m), np.cbrt(s)
    L = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
    a = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
    b2 = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
    return L, a, b2


def oklab_to_rgb(L: float, a: float, b: float) -> tuple[float, float, float]:
    l_ = L + 0.3963377774 * a + 0.2158037573 * b
    m_ = L - 0.1055613458 * a - 0.0638541728 * b
    s_ = L - 0.0897333639 * a - 1.2914855480 * b
    l, m, s = l_ ** 3, m_ ** 3, s_ ** 3
    lr = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
    lg = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
    lb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
    return delinearize(lr), delinearize(lg), delinearize(lb)


RAMP = [hex_to_rgb(h) for h in RAMP_HEXES]
RAMP_OKLAB = [rgb_to_oklab(*c) for c in RAMP]


def ramp_color(t: float) -> tuple[float, float, float]:
    t = min(1, max(0, t))
    if t <= 1e-12:
        return RAMP[0]
    if t >= 1 - 1e-12:
        return RAMP[-1]
    x = t * (len(RAMP) - 1)
    i = min(len(RAMP) - 2, int(math.floor(x)))
    f = x - i
    if f <= 1e-12:
        return RAMP[i]
    if f >= 1 - 1e-12:
        return RAMP[i + 1]
    a, b = RAMP_OKLAB[i], RAMP_OKLAB[i + 1]
    lab = tuple(a[k] + (b[k] - a[k]) * f for k in range(3))
    return oklab_to_rgb(*lab)


def percentile(values, p):
    s = sorted(v for v in values if math.isfinite(v))
    if not s:
        return 0.0
    if len(s) == 1:
        return s[0]
    p = min(1, max(0, p))
    idx = p * (len(s) - 1)
    lo = int(math.floor(idx))
    hi = min(len(s) - 1, lo + 1)
    t = idx - lo
    return s[lo] * (1 - t) + s[hi] * t


def median_smooth(values, window=MEDIAN_WINDOW):
    half = window // 2
    out = []
    for i, v in enumerate(values):
        lo, hi = max(0, i - half), min(len(values) - 1, i + half)
        nearby = sorted(values[lo : hi + 1])
        n = len(nearby)
        if n % 2:
            out.append(nearby[n // 2])
        else:
            out.append((nearby[n // 2 - 1] + nearby[n // 2]) / 2)
    return out


def rolling_average(values, lengths, window=ROLLING_WINDOW_M):
    mid = []
    cursor = 0.0
    for length in lengths:
        length = max(0, length)
        mid.append(cursor + length / 2)
        cursor += length
    half = max(window, 1) / 2
    out = []
    for i, value in enumerate(values):
        total = weight = 0.0
        j = i
        while j >= 0:
            d = mid[i] - mid[j]
            if d > half:
                break
            w = 1.0 - d / half
            total += values[j] * w
            weight += w
            j -= 1
        j = i + 1
        while j < len(values):
            d = mid[j] - mid[i]
            if d > half:
                break
            w = 1.0 - d / half
            total += values[j] * w
            weight += w
            j += 1
        out.append(total / weight if weight > 0 else value)
    return out


def synthetic_track(miles=52.0, step_m=40.0):
    """A realistic 52 mi commute: 46–89 mph, smooth cruise, a few slowdowns."""
    total = miles * METERS_PER_MILE
    n = int(total / step_m) + 1
    # Path: a gentle S-curve so the line isn't a straight ruler.
    dist = np.linspace(0, total, n)
    u = dist / total
    x = dist / 1000.0
    y = 10.0 * np.sin(2 * math.pi * u) + 3.0 * np.sin(6 * math.pi * u)
    # Speeds (mph) before smoothing.
    mph = np.zeros(n)
    for i, t in enumerate(u):
        if t < 0.04:  # leaving, 30 → 58
            s = 30 + (58 - 30) * (t / 0.04)
        elif t < 0.10:  # onto the highway, 58 → 74
            s = 58 + (74 - 58) * ((t - 0.04) / 0.06)
        elif t < 0.28:  # cruise ~73 with a little wave
            s = 73 + 3 * math.sin((t - 0.10) / 0.18 * 4 * math.pi)
        elif t < 0.36:  # construction, down to 52
            local = (t - 0.28) / 0.08
            dip = math.sin(local * math.pi)
            s = 73 - 21 * dip
        elif t < 0.62:  # cruise 74–78
            s = 76 + 3 * math.sin((t - 0.36) / 0.26 * 5 * math.pi)
        elif t < 0.72:  # a faster stretch 80–89
            local = (t - 0.62) / 0.10
            s = 77 + 12 * math.sin(local * math.pi)
        elif t < 0.90:  # back to 72–76
            s = 74 + 2.5 * math.sin((t - 0.72) / 0.18 * 3 * math.pi)
        elif t < 0.96:  # exit, 74 → 50
            s = 74 - 24 * ((t - 0.90) / 0.06)
        else:  # arrival, 50 → 32
            s = 50 - 18 * ((t - 0.96) / 0.04)
        # Small GPS-like jitter (median + 100 m window will damp this).
        s += 1.2 * math.sin(i * 0.37) + 0.6 * math.sin(i * 1.1)
        mph[i] = s
    # Segment speeds are at the mid-edge (n-1 values).
    lengths = np.diff(dist)
    raw = (mph[:-1] + mph[1:]) / 2
    return x, y, dist, lengths, raw


def color_for_mph(mph, lo, hi):
    if hi - lo < 3:
        t = 0.5
    else:
        t = min(1, max(0, (mph - lo) / (hi - lo)))
    return ramp_color(t)


def draw_route(ax, x, y, colors, widths, alphas, casing=True, halo=False, halo_slice=None):
    pts = np.column_stack([x, y])
    segs = np.stack([pts[:-1], pts[1:]], axis=1)
    if casing:
        casing_colors = [(0, 0, 0, CASING[3] * a) for a in alphas]
        lc_c = LineCollection(
            segs,
            colors=casing_colors,
            linewidths=[w + 2.4 for w in widths],
            capstyle="round",
            joinstyle="round",
            zorder=2,
        )
        ax.add_collection(lc_c)
    if halo and halo_slice is not None:
        lo, hi = halo_slice
        hsegs = segs[lo:hi]
        lc_h = LineCollection(
            hsegs,
            colors=[HALO] * len(hsegs),
            linewidths=6.2,
            capstyle="butt",
            joinstyle="round",
            zorder=3,
        )
        ax.add_collection(lc_h)
    rgba = [(*c, a) for c, a in zip(colors, alphas)]
    lc = LineCollection(
        segs,
        colors=rgba,
        linewidths=widths,
        capstyle="round",
        joinstyle="round",
        zorder=4,
    )
    ax.add_collection(lc)
    ax.set_aspect("equal")
    pad_x = (x.max() - x.min()) * 0.06
    pad_y = (y.max() - y.min()) * 0.35
    ax.set_xlim(x.min() - pad_x, x.max() + pad_x)
    ax.set_ylim(y.min() - pad_y, y.max() + pad_y)
    ax.set_facecolor(BG)
    ax.axis("off")


def legend_bar(fig, lo, mid, hi, left, bottom, width, height):
    ax = fig.add_axes([left, bottom, width, height])
    n = 256
    grad = np.array([ramp_color(i / (n - 1)) for i in range(n)])
    ax.imshow(grad[np.newaxis, :, :], aspect="auto", extent=[0, 1, 0, 1])
    ax.set_yticks([])
    ax.set_xticks([0, 0.5, 1])
    ax.set_xticklabels(
        [f"{int(round(lo))} mph", f"{int(round(mid))}", f"{int(round(hi))} mph"],
        color="white",
        fontsize=9,
        fontweight="bold",
    )
    ax.tick_params(colors="white", length=0, pad=3)
    for spine in ax.spines.values():
        spine.set_visible(False)
    ax.set_facecolor(BG)


def main():
    x, y, dist, lengths, raw = synthetic_track()
    smooth = rolling_average(median_smooth(list(raw)), list(lengths))
    lo = percentile(smooth, 0.05)
    hi = percentile(smooth, 0.95)
    mid = (lo + hi) / 2
    print(f"scale p5={lo:.1f} mid={mid:.1f} p95={hi:.1f}  min={min(smooth):.1f} max={max(smooth):.1f} mean={sum(smooth)/len(smooth):.1f}")
    # Color per segment (n-1), then a vertex color for the line collection.
    seg_colors = [color_for_mph(v, lo, hi) for v in smooth]
    # For a 52 mi / 8 stretch chip, pick stretch 3 (a construction slowdown) as the selection.
    total = dist[-1]
    stretch = 2  # 0-based, stretch 3
    count = 8
    s0 = total * stretch / count
    s1 = total * (stretch + 1) / count
    # segment i goes from dist[i] to dist[i+1]
    sel = [(dist[i] + dist[i + 1]) / 2 >= s0 and (dist[i] + dist[i + 1]) / 2 < s1 for i in range(len(smooth))]
    sel_lo = next(i for i, v in enumerate(sel) if v)
    sel_hi = len(sel) - 1 - next(i for i, v in enumerate(reversed(sel)) if v) + 1

    fig = plt.figure(figsize=(11.2, 7.6), dpi=140, facecolor="#12141a")
    fig.suptitle(
        "Ghost Lap heat map preview  ·  52 mi synthetic commute  ·  5th–95th percentile",
        color="white",
        fontsize=13,
        fontweight="bold",
        y=0.975,
    )

    ax1 = fig.add_axes([0.04, 0.38, 0.92, 0.54])
    ax1.set_title("Whole drive", color="#e8e8e8", fontsize=11, loc="left", pad=6)
    draw_route(
        ax1, x, y, seg_colors,
        widths=[3.2] * len(seg_colors),
        alphas=[1.0] * len(seg_colors),
        casing=True,
    )
    # start / end dots
    ax1.scatter([x[0]], [y[0]], s=36, c="#7df5e0", zorder=5, edgecolors="black", linewidths=0.6)
    ax1.scatter([x[-1]], [y[-1]], s=36, c="#73f299", zorder=5, edgecolors="black", linewidths=0.6)
    ax1.text(x[0], y[0] + 2.4, "Start", color="white", fontsize=8, ha="center")
    ax1.text(x[-1], y[-1] + 2.4, "End", color="white", fontsize=8, ha="center")

    ax2 = fig.add_axes([0.04, 0.08, 0.92, 0.26])
    ax2.set_title(
        "Stretch 3 selected  ·  heat colors kept, thin white halo, rest at 38%",
        color="#e8e8e8",
        fontsize=11,
        loc="left",
        pad=6,
    )
    widths = [4.2 if s else 3.2 for s in sel]
    alphas = [1.0 if s else DIM for s in sel]
    draw_route(
        ax2, x, y, seg_colors,
        widths=widths,
        alphas=alphas,
        casing=True,
        halo=True,
        halo_slice=(sel_lo, sel_hi),
    )

    legend_bar(fig, lo, mid, hi, 0.22, 0.015, 0.56, 0.028)

    # Caption of the slowest stop so the police-red choice is visible in the file.
    fig.text(
        0.04,
        0.018,
        f"Slowest stop #E8501E (deep red-orange), not police #FF5C73.  "
        f"Scale {int(round(lo))}–{int(round(hi))} mph.",
        color="#bbbbbb",
        fontsize=7.5,
    )

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    fig.savefig(OUT, facecolor=fig.get_facecolor())
    print("wrote", OUT, os.path.getsize(OUT), "bytes")


if __name__ == "__main__":
    sys.exit(main())
