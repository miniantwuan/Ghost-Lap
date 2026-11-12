#!/usr/bin/env python3
"""Render a preview of Ghost Lap's summary heat map (palette, OKLab lerp,
3-point median, color-only Gaussian σ = 140 m, 5th–95th percentile of the
color-smoothed speeds, dark casing, selected-stretch outline).

Not used by the app. Run:

    /tmp/hm-venv/bin/python tools/render_heatmap_preview.py

Writes /workspace/feedback/heatmap-preview.png and
/workspace/feedback/heatmap-preview-zoom.png (not committed).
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

# Must stay in sync with SpeedHeatmap.rampHexes / slowestStopHex / colorSmoothSigmaMeters.
SLOWEST_STOP_HEX = 0xE8501E
RAMP_HEXES = [
    SLOWEST_STOP_HEX,  # #E8501E deep red-orange (slow); not police #FF5C73 / #B82433
    0xF18C14,  # orange
    0xF5D220,  # yellow
    0x3DCC3A,  # green (mid)
    0x1ACFCF,  # cyan
    0x2B6FFF,  # blue (fast)
]
COLOR_SMOOTH_SIGMA_M = 140.0
MEDIAN_WINDOW = 3
METERS_PER_MILE = 1609.344
BG = "#1f3a2a"
CASING = (0, 0, 0, 0.70)
HALO = (1, 1, 1, 0.42)
DIM = 0.38
OUT = "/workspace/feedback/heatmap-preview.png"
OUT_ZOOM = "/workspace/feedback/heatmap-preview-zoom.png"
DPI = 420  # 3× the original 140 dpi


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
BG_RGB = tuple(int(BG[i : i + 2], 16) / 255 for i in (1, 3, 5))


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


def lerp_oklab(c0, c1, t):
    a = rgb_to_oklab(*c0)
    b = rgb_to_oklab(*c1)
    lab = tuple(a[k] + (b[k] - a[k]) * t for k in range(3))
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
    """Port of SpeedHeatmap.medianSmoothOptional for non-nil values."""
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


def gaussian_smooth(values, lengths, sigma=COLOR_SMOOTH_SIGMA_M):
    """Port of SpeedHeatmap.gaussianSmooth: symmetric Gaussian by midpoint distance."""
    n = len(values)
    sigma = max(sigma, 1.0)
    radius = 3 * sigma
    mid = []
    cursor = 0.0
    for length in lengths:
        length = max(0.0, length)
        mid.append(cursor + length / 2)
        cursor += length
    inv = 1.0 / (2.0 * sigma * sigma)
    out = []
    for i in range(n):
        total = weight = 0.0
        j = i
        while j >= 0:
            d = mid[i] - mid[j]
            if d > radius:
                break
            w = math.exp(-d * d * inv)
            total += values[j] * w
            weight += w
            j -= 1
        j = i + 1
        while j < n:
            d = mid[j] - mid[i]
            if d > radius:
                break
            w = math.exp(-d * d * inv)
            total += values[j] * w
            weight += w
            j += 1
        out.append(total / weight if weight > 0 else values[i])
    return out


def synthetic_track(miles=52.0, step_m=40.0, seed=42):
    """A realistic 52 mi commute with ±2–3 mph GPS jitter and a 0.25 mi slowdown."""
    total = miles * METERS_PER_MILE
    n = int(total / step_m) + 1
    dist = np.linspace(0, total, n)
    u = dist / total
    x = dist / 1000.0
    y = 10.0 * np.sin(2 * math.pi * u) + 3.0 * np.sin(6 * math.pi * u)

    # Underlying true speed (mph), before GPS noise. Dip is exactly 0.25 mi.
    dip_half_m = 0.125 * METERS_PER_MILE
    dip_center_m = 0.34 * total  # after a long cruise, before a faster stretch
    mph = np.zeros(n)
    for i, (t, d) in enumerate(zip(u, dist)):
        off = abs(d - dip_center_m)
        if off <= dip_half_m:
            # Smooth-edged 50 mph floor, 0.25 mi wide at the shoulders.
            local = off / dip_half_m  # 0 at center, 1 at edge
            s = 50 + (75 - 50) * (local ** 2)  # stays near 50 in the middle
        elif t < 0.04:
            s = 30 + (58 - 30) * (t / 0.04)
        elif t < 0.10:
            s = 58 + (74 - 58) * ((t - 0.04) / 0.06)
        elif t < 0.28:
            s = 73 + 3 * math.sin((t - 0.10) / 0.18 * 4 * math.pi)
        elif t < 0.62:
            s = 76 + 3 * math.sin((t - 0.36) / 0.26 * 5 * math.pi)
        elif t < 0.72:
            local = (t - 0.62) / 0.10
            s = 77 + 12 * math.sin(local * math.pi)
        elif t < 0.90:
            s = 74 + 2.5 * math.sin((t - 0.72) / 0.18 * 3 * math.pi)
        elif t < 0.96:
            s = 74 - 24 * ((t - 0.90) / 0.06)
        else:
            s = 50 - 18 * ((t - 0.96) / 0.04)
        mph[i] = s

    # Realistic per-point GPS speed noise, about ±2–3 mph. Fixed seed.
    rng = np.random.default_rng(seed)
    jitter = rng.normal(0.0, 1.7, size=n)
    jitter = np.clip(jitter, -3.0, 3.0)
    mph = mph + jitter

    lengths = np.diff(dist)
    raw = (mph[:-1] + mph[1:]) / 2
    return x, y, dist, lengths, raw, dip_center_m


def color_for_mph(mph, lo, hi):
    if hi - lo < 3:
        t = 0.5
    else:
        t = min(1, max(0, (mph - lo) / (hi - lo)))
    return ramp_color(t)


def blend_toward_bg(color, alpha):
    """Blend toward BG instead of using alpha: MapKit draws one polyline at one opacity,
    while stacked matplotlib caps would accumulate alpha."""
    return tuple(cc * alpha + b * (1 - alpha) for cc, b in zip(color[:3], BG_RGB)) + (1.0,)


def densify(x, y, colors, step):
    """Interpolate the path so adjacent samples are at most `step` apart (same units as x, y).
    Colors are lerped in OKLab. Returns vertex arrays (one longer than the segment count)."""
    xs = [float(x[0])]
    ys = [float(y[0])]
    cs = [colors[0]]
    for i in range(1, len(x)):
        dx = float(x[i] - x[i - 1])
        dy = float(y[i] - y[i - 1])
        dist = math.hypot(dx, dy)
        n = max(1, int(math.ceil(dist / step)))
        c0 = colors[min(i - 1, len(colors) - 1)]
        c1 = colors[min(i, len(colors) - 1)]
        for k in range(1, n + 1):
            t = k / n
            xs.append(float(x[i - 1]) + dx * t)
            ys.append(float(y[i - 1]) + dy * t)
            cs.append(lerp_oklab(c0, c1, t) if k < n else c1)
    return np.asarray(xs), np.asarray(ys), cs


def draw_route(
    ax,
    x,
    y,
    colors,
    width=3.2,
    alphas=None,
    casing=True,
    halo=False,
    halo_slice=None,
    highlight_width=4.2,
):
    """One continuous path: casing is a single solid plot(); heat is a finely
    subdivided LineCollection with butt caps so pieces never overlap."""
    nseg = len(x) - 1
    if alphas is None:
        alphas = [1.0] * nseg
    # Vertex alphas (for densify): use the incoming segment's alpha at each vertex.
    vert_alpha = [alphas[0]] + list(alphas)
    vert_colors = [blend_toward_bg(c, a)[:3] for c, a in zip(colors, vert_alpha)]

    # Densify to ~8 m (x is in km) so each butt-capped piece is sub-pixel at 420 dpi.
    xf, yf, cf = densify(x, y, vert_colors, step=0.008)

    if casing:
        case_c = tuple(b * (1 - CASING[3]) for b in BG_RGB)
        ax.plot(
            xf,
            yf,
            color=case_c,
            linewidth=width + 2.4,
            solid_capstyle="round",
            solid_joinstyle="round",
            antialiased=True,
            zorder=2,
        )
    if halo and halo_slice is not None:
        lo, hi = halo_slice
        # halo_slice is in original segment indices; map to a distance range.
        # Use the original (x, y) slice, then densify.
        hx, hy = x[lo : hi + 1], y[lo : hi + 1]
        if len(hx) >= 2:
            hxf, hyf, _ = densify(hx, hy, [(1, 1, 1)] * len(hx), step=0.008)
            ax.plot(
                hxf,
                hyf,
                color=HALO,
                linewidth=highlight_width + 2.0,
                solid_capstyle="butt",
                solid_joinstyle="round",
                antialiased=True,
                zorder=3,
            )

    pts = np.column_stack([xf, yf])
    segs = np.stack([pts[:-1], pts[1:]], axis=1)
    # Mid-segment color (OKLab already interpolated at vertices).
    midc = [cf[i] + (1.0,) if len(cf[i]) == 3 else cf[i] for i in range(len(segs))]
    # Highlight segments a touch wider: map back via original alphas, interpolated.
    # Use a single width; the selected stretch is drawn on top separately if needed.
    widths = width
    if halo and halo_slice is not None:
        # Two collections: dim rest, full-width highlight, both butt, no overlap.
        lo, hi = halo_slice
        # Approximate: color already blended; just use highlight_width on the
        # densified range corresponding to original indices lo:hi.
        # We'll compute densified index bounds by arc length fraction.
        orig_dist = np.concatenate([[0], np.cumsum(np.hypot(np.diff(x), np.diff(y)))])
        fine_dist = np.concatenate([[0], np.cumsum(np.hypot(np.diff(xf), np.diff(yf)))])
        total = orig_dist[-1] if orig_dist[-1] > 0 else 1
        d0 = orig_dist[lo] / total * fine_dist[-1]
        d1 = orig_dist[min(hi, len(orig_dist) - 1)] / total * fine_dist[-1]
        in_hi = (fine_dist[:-1] >= d0) & (fine_dist[:-1] < d1)
        rest_w = np.where(in_hi, highlight_width, width)
        widths = rest_w
    lc = LineCollection(
        segs,
        colors=midc,
        linewidths=widths,
        capstyle="butt",
        joinstyle="round",
        antialiaseds=True,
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


def setup_axes(ax, x, y, pad_x_frac=0.06, pad_y_frac=0.35, xlim=None, ylim=None):
    ax.set_aspect("equal")
    if xlim is None:
        pad_x = (x.max() - x.min()) * pad_x_frac
        xlim = (x.min() - pad_x, x.max() + pad_x)
    if ylim is None:
        pad_y = (y.max() - y.min()) * pad_y_frac
        ylim = (y.min() - pad_y, y.max() + pad_y)
    ax.set_xlim(*xlim)
    ax.set_ylim(*ylim)
    ax.set_facecolor(BG)
    ax.axis("off")


def main():
    x, y, dist, lengths, raw, dip_center = synthetic_track()
    median = median_smooth(list(raw))
    color = gaussian_smooth(median, list(lengths))
    lo = percentile(color, 0.05)
    hi = percentile(color, 0.95)
    mid = (lo + hi) / 2
    print(
        f"scale p5={lo:.1f} mid={mid:.1f} p95={hi:.1f}  "
        f"min={min(color):.1f} max={max(color):.1f} mean={sum(color)/len(color):.1f}  "
        f"sigma={COLOR_SMOOTH_SIGMA_M} m"
    )
    # Vertex colors: n points, segment colors live on n-1 edges; use edge i for vertex i+1.
    # For a continuous path we want a color at every vertex. Use the smoothed speed
    # at the incoming segment, and the first segment's color at vertex 0.
    seg_colors = [color_for_mph(v, lo, hi) for v in color]
    vert_colors = [seg_colors[0]] + seg_colors  # length n, matches x,y

    total = dist[-1]
    # Select the stretch that contains the 0.25 mi slowdown.
    stretch_frac = dip_center / total
    count = 8
    stretch = min(count - 1, int(stretch_frac * count))
    s0 = total * stretch / count
    s1 = total * (stretch + 1) / count
    sel = [
        (dist[i] + dist[i + 1]) / 2 >= s0 and (dist[i] + dist[i + 1]) / 2 < s1
        for i in range(len(color))
    ]
    sel_lo = next(i for i, v in enumerate(sel) if v)
    sel_hi = len(sel) - 1 - next(i for i, v in enumerate(reversed(sel)) if v) + 1

    fig = plt.figure(figsize=(11.2, 7.6), dpi=DPI, facecolor=BG)
    fig.suptitle(
        "Ghost Lap heat map preview  ·  52 mi synthetic commute  ·  "
        "color Gaussian σ = 140 m  ·  5th–95th of color-smoothed speeds",
        color="white",
        fontsize=13,
        fontweight="bold",
        y=0.975,
    )

    ax1 = fig.add_axes([0.04, 0.38, 0.92, 0.54])
    ax1.set_title("Whole drive", color="#e8e8e8", fontsize=11, loc="left", pad=6)
    draw_route(ax1, x, y, vert_colors, width=3.2, casing=True)
    ax1.scatter([x[0]], [y[0]], s=36, c="#7df5e0", zorder=5, edgecolors="black", linewidths=0.6)
    ax1.scatter([x[-1]], [y[-1]], s=36, c="#73f299", zorder=5, edgecolors="black", linewidths=0.6)
    ax1.text(x[0], y[0] + 2.4, "Start", color="white", fontsize=8, ha="center")
    ax1.text(x[-1], y[-1] + 2.4, "End", color="white", fontsize=8, ha="center")

    ax2 = fig.add_axes([0.04, 0.08, 0.92, 0.26])
    ax2.set_title(
        f"Stretch {stretch + 1} selected  ·  heat colors kept, thin white halo, rest at 38%",
        color="#e8e8e8",
        fontsize=11,
        loc="left",
        pad=6,
    )
    alphas = [1.0 if s else DIM for s in sel]
    # Vertex alphas: first vertex follows first segment.
    vert_alphas = [alphas[0]] + alphas
    # draw_route expects alphas per original segment (n-1). Pass those.
    draw_route(
        ax2,
        x,
        y,
        vert_colors,
        width=3.2,
        alphas=alphas,
        casing=True,
        halo=True,
        halo_slice=(sel_lo, sel_hi),
        highlight_width=4.2,
    )

    legend_bar(fig, lo, mid, hi, 0.22, 0.015, 0.56, 0.028)
    fig.text(
        0.04,
        0.018,
        f"Slowest stop #E8501E (deep red-orange), not police #FF5C73.  "
        f"Scale {int(round(lo))}–{int(round(hi))} mph.  "
        f"Color σ = {int(COLOR_SMOOTH_SIGMA_M)} m.  "
        f"±2–3 mph GPS jitter, 0.25 mi slowdown.",
        color="#bbbbbb",
        fontsize=7.5,
    )

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    fig.savefig(OUT, facecolor=fig.get_facecolor(), bbox_inches="tight", pad_inches=0.35)
    print("wrote", OUT, os.path.getsize(OUT), "bytes")

    # Zoomed crop: cruise approaching the 0.25 mi slowdown, the dip itself, and cruise after.
    # 3 mi window. A short, wide axes (equal aspect) so the path fills the width.
    z0 = dip_center - 1.5 * METERS_PER_MILE
    z1 = dip_center + 1.5 * METERS_PER_MILE
    mask = (dist >= z0) & (dist <= z1)
    idx = np.where(mask)[0]
    lo_i, hi_i = int(idx[0]), int(idx[-1])
    hi_i = min(len(x) - 1, hi_i + 1)
    zx, zy = x[lo_i : hi_i + 1], y[lo_i : hi_i + 1]
    zc = vert_colors[lo_i : hi_i + 1]

    # Height is chosen so equal-aspect x-span fills the axes width.
    span_x = float(zx.max() - zx.min())
    span_y = float(zy.max() - zy.min())
    pad_x = span_x * 0.06
    pad_y = span_y * 0.45 + 0.15
    vis_x = span_x + 2 * pad_x
    vis_y = span_y + 2 * pad_y
    fig_w = 11.0
    ax_w, ax_left, ax_bot, ax_h_frac = 0.94, 0.03, 0.20, None
    # axes height in inches = axes width in inches * vis_y / vis_x
    ax_w_in = fig_w * ax_w
    ax_h_in = ax_w_in * vis_y / vis_x
    # title + legend room
    fig_h = ax_h_in / 0.68 + 0.15
    figz = plt.figure(figsize=(fig_w, fig_h), dpi=DPI, facecolor=BG)
    axz = figz.add_axes([ax_left, ax_bot, ax_w, 0.68])
    axz.set_title(
        "Zoom  ·  cruise + 0.25 mi slowdown  ·  color Gaussian σ = 140 m  ·  420 dpi",
        color="#e8e8e8",
        fontsize=12,
        loc="left",
        pad=8,
    )
    draw_route(axz, zx, zy, zc, width=6.5, casing=True)
    axz.set_xlim(zx.min() - pad_x, zx.max() + pad_x)
    axz.set_ylim(zy.min() - pad_y, zy.max() + pad_y)
    dip_i = int(np.argmin(np.abs(dist - dip_center)))
    axz.annotate(
        "0.25 mi slowdown",
        xy=(x[dip_i], y[dip_i]),
        xytext=(x[dip_i], y[dip_i] + pad_y * 0.62),
        color="white",
        fontsize=9,
        ha="center",
        arrowprops=dict(arrowstyle="->", color="white", lw=0.8),
    )
    legend_bar(figz, lo, mid, hi, 0.22, 0.05, 0.56, 0.07)
    figz.text(
        0.04,
        0.018,
        "No green/cyan flicker on the cruise; slowdown reaches warm colors; edges are a single path.",
        color="#bbbbbb",
        fontsize=8,
    )
    figz.savefig(OUT_ZOOM, facecolor=figz.get_facecolor(), bbox_inches="tight", pad_inches=0.3)
    print("wrote", OUT_ZOOM, os.path.getsize(OUT_ZOOM), "bytes")

    # Diagnostics for flicker in the zoom window (cruise portions only).
    cruise_idx = [i for i in range(lo_i, hi_i) if abs(dist[i] - dip_center) > 0.2 * METERS_PER_MILE]
    if cruise_idx:
        hues = []
        for i in cruise_idx:
            c = vert_colors[i]
            r, g, b = c
            mx, mn = max(c), min(c)
            d = mx - mn
            if d < 1e-9:
                h = 0
            elif mx == r:
                h = (g - b) / d * 60
            elif mx == g:
                h = (2 + (b - r) / d) * 60
            else:
                h = (4 + (r - g) / d) * 60
            if h < 0:
                h += 360
            hues.append(h)
        crossings = 0
        # green ~120–150, cyan ~170–200; a crossing of 160 is a named-color flip
        for a, b in zip(hues, hues[1:]):
            if (a - 160) * (b - 160) < 0:
                crossings += 1
        print(f"zoom-cruise hue range {min(hues):.0f}–{max(hues):.0f}, threshold crossings {crossings}")
        print(f"zoom-cruise color mph {min(color[i] for i in cruise_idx if i < len(color)):.2f}–"
              f"{max(color[i] for i in cruise_idx if i < len(color)):.2f}")
    dip_vals = [color[i] for i in range(len(color)) if abs(dist[i] - dip_center) < 80]
    print(f"dip-center color mph ≈ {sum(dip_vals)/len(dip_vals) if dip_vals else 'n/a'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
