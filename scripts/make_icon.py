#!/usr/bin/env python3
"""Generates Glidepath's original app icon (Resources/AppIcon-1024.png).

A paper plane climbing a warm amber glide trail across a smoked-glass squircle.
Everything is drawn procedurally with Pillow + NumPy; no third-party artwork.
Run from the repo root:  python3 scripts/make_icon.py
"""

from __future__ import annotations

import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

FINAL = 1024
SS = 2
W = FINAL * SS
SCALE = W / 1024.0
SUPER = 2  # extra supersampling for shape masks / line art


# ---------------------------------------------------------------------------
# Helpers (all coordinates are in 1024-design units)
# ---------------------------------------------------------------------------

def s(v: float) -> float:
    return v * SCALE


def pts(points):
    return [(s(x), s(y)) for x, y in points]


def poly_mask(points, blur: float = 0.0) -> Image.Image:
    big = W * SUPER
    m = Image.new("L", (big, big), 0)
    d = ImageDraw.Draw(m)
    d.polygon([(x * SCALE * SUPER, y * SCALE * SUPER) for x, y in points], fill=255)
    m = m.resize((W, W), Image.LANCZOS)
    if blur > 0:
        m = m.filter(ImageFilter.GaussianBlur(blur))
    return m


def rounded_mask(inset: float, radius: float) -> Image.Image:
    big = W * SUPER
    m = Image.new("L", (big, big), 0)
    d = ImageDraw.Draw(m)
    x0, y0 = inset * SCALE * SUPER, inset * SCALE * SUPER
    x1, y1 = (1024 - inset) * SCALE * SUPER, (1024 - inset) * SCALE * SUPER
    d.rounded_rectangle([x0, y0, x1, y1], radius=radius * SCALE * SUPER, fill=255)
    return m.resize((W, W), Image.LANCZOS)


def grid():
    ys, xs = np.mgrid[0:W, 0:W].astype(np.float32)
    return xs / SCALE, ys / SCALE


def lerp_stops(t: np.ndarray, stops):
    """t in [0,1]; stops = [(pos, (r,g,b)), ...] with 0..255 colors. Returns float32 RGB 0..1."""
    flat = t.reshape(-1)
    positions = [p for p, _ in stops]
    out = np.empty((flat.shape[0], 3), dtype=np.float32)
    for channel in range(3):
        values = [c[channel] / 255.0 for _, c in stops]
        out[:, channel] = np.interp(flat, positions, values)
    return out.reshape(t.shape + (3,))


def linear_t(origin, direction):
    xx, yy = grid()
    ox, oy = origin
    dx, dy = direction
    length = math.hypot(dx, dy)
    ux, uy = dx / length, dy / length
    t = (xx - ox) * ux + (yy - oy) * uy
    t_min = (-ox) * ux + (-oy) * uy if ux > 0 else (1024 - ox) * ux + (-oy) * uy
    # Robust normalization from the projection's actual range over the canvas corners.
    corners = [(0, 0), (1024, 0), (0, 1024), (1024, 1024)]
    projections = [(cx - ox) * ux + (cy - oy) * uy for cx, cy in corners]
    lo, hi = min(projections), max(projections)
    return np.clip((t - lo) / (hi - lo + 1e-6), 0.0, 1.0)


def rgba_from(rgb: np.ndarray, alpha: np.ndarray | Image.Image) -> Image.Image:
    """rgb: float HxWx3 0..1; alpha: float HxW 0..1 or PIL L mask."""
    if isinstance(alpha, Image.Image):
        a = np.asarray(alpha, dtype=np.float32) / 255.0
    else:
        a = alpha.astype(np.float32)
    arr = np.empty((W, W, 4), dtype=np.uint8)
    arr[..., :3] = np.clip(rgb * 255.0 + 0.5, 0, 255).astype(np.uint8)
    arr[..., 3] = np.clip(a * 255.0 + 0.5, 0, 255).astype(np.uint8)
    return Image.fromarray(arr, mode="RGBA")


def mask_to_image(mask: Image.Image) -> np.ndarray:
    return np.asarray(mask, dtype=np.float32) / 255.0


def mask_float(mask: Image.Image) -> np.ndarray:
    return mask_to_image(mask)


def clipped(layer: Image.Image, clip: Image.Image) -> Image.Image:
    """Multiply a layer's alpha by a clip mask."""
    r, g, b, a = layer.split()
    a = ImageChops.multiply(a, clip)
    return Image.merge("RGBA", (r, g, b, a))


def multiply_alpha(layer: Image.Image, factor: float) -> Image.Image:
    r, g, b, a = layer.split()
    lut = [min(255, int(round(v * factor))) for v in range(256)]
    return Image.merge("RGBA", (r, g, b, a.point(lut)))


def bezier(p0, p1, p2, steps=240):
    result = []
    for i in range(steps + 1):
        t = i / steps
        x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t ** 2 * p2[0]
        y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t ** 2 * p2[1]
        result.append((x, y))
    return result


def draw_trail_layer(width_scale: float = 1.0) -> Image.Image:
    """Dashed, glowing glide-trail curving up toward the plane's tail."""
    big = W * SUPER
    layer = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    curve = bezier((176, 848), (332, 842), (486, 700))
    n = len(curve)
    dashes = [(0.02, 0.085), (0.135, 0.20), (0.25, 0.33), (0.375, 0.475),
              (0.52, 0.635), (0.675, 0.80), (0.84, 0.965)]
    for index, (t0, t1) in enumerate(dashes):
        i0, i1 = int(t0 * (n - 1)), int(t1 * (n - 1))
        segment = curve[i0:i1 + 1]
        progress = (index + 0.5) / len(dashes)
        width = (10.0 + 4.5 * progress) * width_scale
        color = (
            int(255),
            int(168 + 44 * progress),
            int(92 + 62 * progress),
            int(110 + 140 * progress),
        )
        coords = [(x * SCALE * SUPER, y * SCALE * SUPER) for x, y in segment]
        d.line(coords, fill=color, width=int(round(width * SCALE * SUPER)), joint="curve")
        radius = width * SCALE * SUPER / 2.0
        for cx, cy in (coords[0], coords[-1]):
            d.ellipse([cx - radius, cy - radius, cx + radius, cy + radius], fill=color)
    return layer.resize((W, W), Image.LANCZOS)


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    out_path = root / "Resources" / "AppIcon-1024.png"
    out_path.parent.mkdir(parents=True, exist_ok=True)

    body = rounded_mask(84, 188)
    inner = rounded_mask(87.5, 184.5)
    ring = ImageChops.subtract(body, inner)

    canvas = Image.new("RGBA", (W, W), (0, 0, 0, 0))

    # --- Body drop shadow ---------------------------------------------------
    shadow_mask = rounded_mask(84, 188)
    shadow_mask = ImageChops.offset(shadow_mask, 0, int(s(18)))
    # Offset wraps around the image edge; clear the top band that wrapped.
    wrapped = Image.new("L", (W, W), 0)
    wrapped.paste(shadow_mask.crop((0, int(s(18)), W, W)), (0, int(s(18))))
    shadow_blur = wrapped.filter(ImageFilter.GaussianBlur(s(24)))
    shadow_alpha = np.asarray(shadow_blur, dtype=np.float32) / 255.0 * 0.42
    canvas.alpha_composite(rgba_from(np.zeros((W, W, 3), dtype=np.float32), shadow_alpha))

    # --- Body fill ----------------------------------------------------------
    xx, yy = grid()

    def screen(base, color, intensity):
        c = np.array(color, dtype=np.float32) / 255.0
        k = np.clip(intensity, 0.0, 1.0)[..., None]
        return 1.0 - (1.0 - base) * (1.0 - c[None, None, :] * k)

    t_vertical = np.clip(yy / 1024.0, 0.0, 1.0)
    base_rgb = lerp_stops(t_vertical, [
        (0.00, (31, 37, 66)),
        (0.42, (19, 23, 41)),
        (0.78, (10, 13, 23)),
        (1.00, (6, 8, 14)),
    ])

    # Warm glow upper-right where the plane climbs into the light.
    d_warm = np.sqrt((xx - 715.0) ** 2 + (yy - 300.0) ** 2) / 640.0
    warm = np.clip(1.0 - d_warm, 0.0, 1.0) ** 2.1
    base_rgb = screen(base_rgb, (255, 120, 30), warm * 0.88)
    d_hot = np.sqrt((xx - 760.0) ** 2 + (yy - 262.0) ** 2) / 280.0
    base_rgb = screen(base_rgb, (255, 174, 84), np.clip(1.0 - d_hot, 0.0, 1.0) ** 2.4 * 0.42)

    # Cool depth glow lower-left.
    d_cool = np.sqrt((xx - 150.0) ** 2 + (yy - 900.0) ** 2) / 560.0
    base_rgb = screen(base_rgb, (40, 92, 132), np.clip(1.0 - d_cool, 0.0, 1.0) ** 2.0 * 0.24)

    # Subtle horizon band low in the tile.
    horizon = np.exp(-((yy - 822.0) / 26.0) ** 2) * np.clip(1.0 - np.abs(xx - 512.0) / 520.0, 0.0, 1.0)
    base_rgb = screen(base_rgb, (255, 150, 70), horizon * 0.16)

    # Gentle vignette toward the bottom and corners.
    vignette = np.clip((yy - 560.0) / 464.0, 0.0, 1.0) ** 1.8
    base_rgb = base_rgb * (1.0 - 0.26 * vignette[..., None])

    body_alpha = mask_float(body)
    canvas.alpha_composite(rgba_from(base_rgb, body_alpha))

    # --- Faint guide arcs in the background ---------------------------------
    arcs_big = W * SUPER
    arcs = Image.new("RGBA", (arcs_big, arcs_big), (0, 0, 0, 0))
    ad = ImageDraw.Draw(arcs)
    for radius, alpha in ((430, 18), (590, 12), (760, 8)):
        cx, cy = 250, 1030
        box = [(cx - radius) * SCALE * SUPER, (cy - radius) * SCALE * SUPER,
               (cx + radius) * SCALE * SUPER, (cy + radius) * SCALE * SUPER]
        ad.arc(box, start=270, end=360, fill=(255, 214, 170, alpha), width=int(2.2 * SCALE * SUPER))
    arcs = arcs.resize((W, W), Image.LANCZOS)
    canvas.alpha_composite(clipped(arcs, body))

    # --- Glide trail --------------------------------------------------------
    trail = draw_trail_layer(1.0)
    trail_glow = trail.filter(ImageFilter.GaussianBlur(s(15)))
    trail_glow = multiply_alpha(trail_glow, 0.85)
    canvas.alpha_composite(clipped(trail_glow, body))
    canvas.alpha_composite(clipped(trail, body))

    # --- Paper plane --------------------------------------------------------
    N = (762.0, 252.0)   # nose
    L = (212.0, 498.0)   # left wing tip
    K = (492.0, 584.0)   # keel / fold notch
    T = (560.0, 772.0)   # tail tip

    wing_top = poly_mask([N, L, K])
    wing_bottom = poly_mask([N, K, T])
    wing_union = ImageChops.lighter(wing_top, wing_bottom)

    # Plane shadow
    ps = ImageChops.offset(wing_union, int(s(12)), int(s(20)))
    ps_clear = Image.new("L", (W, W), 0)
    ps_clear.paste(ps.crop((0, int(s(20)), W, W)), (int(s(12)), int(s(20))))
    ps_blur = ps_clear.filter(ImageFilter.GaussianBlur(s(20)))
    ps_alpha = np.asarray(ps_blur, dtype=np.float32) / 255.0 * 0.55
    canvas.alpha_composite(rgba_from(np.zeros((W, W, 3), dtype=np.float32), ps_alpha))

    # Underlay in case anti-aliased wing masks leave a hairline seam.
    underlay_color = np.zeros((W, W, 3), dtype=np.float32)
    underlay_color[..., :] = np.array((226, 106, 36), dtype=np.float32) / 255.0
    canvas.alpha_composite(rgba_from(underlay_color, mask_float(wing_union)))

    # Upper wing: crease orange → warm amber → sunlit cream at the wing tip.
    crease_mid = ((N[0] + K[0]) / 2.0, (N[1] + K[1]) / 2.0)
    t_top = linear_t(crease_mid, (L[0] - crease_mid[0], L[1] - crease_mid[1]))
    top_rgb = lerp_stops(t_top, [
        (0.00, (246, 132, 44)),
        (0.30, (255, 164, 74)),
        (0.68, (255, 206, 140)),
        (1.00, (255, 240, 206)),
    ])
    canvas.alpha_composite(rgba_from(top_rgb, mask_float(wing_top)))

    # Lower keel: deeper burnt orange falling into shadow toward the tail.
    t_bottom = linear_t(crease_mid, (T[0] - crease_mid[0], T[1] - crease_mid[1]))
    bottom_rgb = lerp_stops(t_bottom, [
        (0.00, (244, 128, 42)),
        (0.42, (222, 96, 30)),
        (0.78, (176, 64, 18)),
        (1.00, (126, 41, 12)),
    ])
    canvas.alpha_composite(rgba_from(bottom_rgb, mask_float(wing_bottom)))

    # Crease: soft shadow on the keel side plus a crisp highlight on the wing side.
    line_big = W * SUPER
    crease_shadow = Image.new("RGBA", (line_big, line_big), (0, 0, 0, 0))
    cd = ImageDraw.Draw(crease_shadow)
    cd.line([(N[0] * SCALE * SUPER, N[1] * SCALE * SUPER), (K[0] * SCALE * SUPER, K[1] * SCALE * SUPER)],
            fill=(110, 34, 6, 120), width=int(11 * SCALE * SUPER))
    cd.ellipse([K[0] * SCALE * SUPER - 18 * SCALE, K[1] * SCALE * SUPER - 18 * SCALE,
                K[0] * SCALE * SUPER + 18 * SCALE, K[1] * SCALE * SUPER + 18 * SCALE], fill=(110, 34, 6, 120))
    crease_shadow = crease_shadow.resize((W, W), Image.LANCZOS).filter(ImageFilter.GaussianBlur(s(5)))
    canvas.alpha_composite(clipped(crease_shadow, wing_bottom))

    crease_hi = Image.new("RGBA", (line_big, line_big), (0, 0, 0, 0))
    ch = ImageDraw.Draw(crease_hi)
    # Nudge the highlight line slightly toward the lit wing so it sits on the fold.
    shift = (-2.2, -2.2)
    ch.line([((N[0] + shift[0]) * SCALE * SUPER, (N[1] + shift[1]) * SCALE * SUPER),
             ((K[0] + shift[0]) * SCALE * SUPER, (K[1] + shift[1]) * SCALE * SUPER)],
            fill=(255, 247, 228, 175), width=int(2.4 * SCALE * SUPER))
    crease_hi = crease_hi.resize((W, W), Image.LANCZOS).filter(ImageFilter.GaussianBlur(s(0.5)))
    canvas.alpha_composite(clipped(crease_hi, wing_top))

    # Soft sun kiss along the lower leading edge (N → T).
    edge = Image.new("RGBA", (line_big, line_big), (0, 0, 0, 0))
    ed = ImageDraw.Draw(edge)
    ed.line([(N[0] * SCALE * SUPER, N[1] * SCALE * SUPER), (T[0] * SCALE * SUPER, T[1] * SCALE * SUPER)],
            fill=(255, 190, 120, 70), width=int(3.0 * SCALE * SUPER))
    edge = edge.resize((W, W), Image.LANCZOS).filter(ImageFilter.GaussianBlur(s(2.2)))
    canvas.alpha_composite(clipped(edge, wing_bottom))

    # --- Rim light ring -----------------------------------------------------
    ring_alpha = np.asarray(ring, dtype=np.float32) / 255.0
    rim_strength = (0.30 * (1.0 - np.clip(yy / 1024.0, 0.0, 1.0)) + 0.05) * ring_alpha
    rim_rgb = np.ones((W, W, 3), dtype=np.float32)
    rim_rgb[..., 0] = 1.0
    rim_rgb[..., 1] = 0.95
    rim_rgb[..., 2] = 0.88
    canvas.alpha_composite(rgba_from(rim_rgb, rim_strength))

    # --- Downsample & save --------------------------------------------------
    final = canvas.resize((FINAL, FINAL), Image.LANCZOS)
    final.save(out_path, "PNG", optimize=True)
    preview = final.resize((256, 256), Image.LANCZOS)
    preview.save(root / "Resources" / "AppIcon-256.png", "PNG", optimize=True)
    print(f"Wrote {out_path} ({out_path.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
