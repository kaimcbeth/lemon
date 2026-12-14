"""Draws Lemon's app icons into assets/icon/. Run: python3 tool/make_icon.py"""
import math
import os
import cairocffi as cairo

OUT = os.path.join(os.path.dirname(__file__), '..', 'assets', 'icon')
os.makedirs(OUT, exist_ok=True)


def rounded_rect(cr, x, y, w, h, r):
    cr.new_sub_path()
    cr.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    cr.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    cr.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    cr.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
    cr.close_path()


def lemon_path(cr, cx, cy, s):
    """A lemon: an oval with a small nub at each end, tilted."""
    cr.save()
    cr.translate(cx, cy)
    cr.rotate(-0.55)
    a, b = 0.40 * s, 0.29 * s  # half-length, half-height
    pts = []
    for i in range(360):
        t = 2 * math.pi * i / 360
        x, y = a * math.cos(t), b * math.sin(t)
        # Pinch the ends into nubs.
        k = abs(math.cos(t)) ** 18
        x *= 1 + 0.13 * k
        y *= 1 - 0.55 * k
        pts.append((x, y))
    cr.move_to(*pts[0])
    for p in pts[1:]:
        cr.line_to(*p)
    cr.close_path()
    cr.restore()


def draw_lemon(cr, cx, cy, s):
    # Shadow
    cr.save()
    cr.translate(0, 0.035 * s)
    lemon_path(cr, cx, cy, s)
    cr.set_source_rgba(0, 0, 0, 0.35)
    cr.fill()
    cr.restore()
    # Body
    lemon_path(cr, cx, cy, s)
    g = cairo.RadialGradient(cx - 0.12 * s, cy - 0.14 * s, 0.02 * s, cx, cy, 0.5 * s)
    g.add_color_stop_rgb(0, 1.0, 0.97, 0.55)
    g.add_color_stop_rgb(0.45, 0.98, 0.85, 0.10)
    g.add_color_stop_rgb(1, 0.86, 0.62, 0.02)
    cr.set_source(g)
    cr.fill_preserve()
    cr.set_source_rgba(0.55, 0.38, 0.0, 0.5)
    cr.set_line_width(0.008 * s)
    cr.stroke()
    # Shine
    cr.save()
    cr.translate(cx - 0.13 * s, cy - 0.12 * s)
    cr.rotate(-0.55)
    cr.scale(0.16 * s, 0.05 * s)
    cr.arc(0, 0, 1, 0, 2 * math.pi)
    cr.restore()
    cr.set_source_rgba(1, 1, 1, 0.55)
    cr.fill()
    # Leaf at the top-right nub
    cr.save()
    cr.translate(cx + 0.27 * s, cy - 0.26 * s)
    cr.rotate(-0.25)
    cr.move_to(0, 0)
    cr.curve_to(0.06 * s, -0.12 * s, 0.20 * s, -0.13 * s, 0.25 * s, -0.10 * s)
    cr.curve_to(0.20 * s, -0.01 * s, 0.08 * s, 0.04 * s, 0, 0)
    cr.close_path()
    lg = cairo.LinearGradient(0, 0, 0.25 * s, -0.1 * s)
    lg.add_color_stop_rgb(0, 0.20, 0.55, 0.20)
    lg.add_color_stop_rgb(1, 0.45, 0.80, 0.30)
    cr.set_source(lg)
    cr.fill()
    cr.move_to(0.01 * s, -0.005 * s)
    cr.curve_to(0.08 * s, -0.06 * s, 0.16 * s, -0.09 * s, 0.24 * s, -0.10 * s)
    cr.set_source_rgba(0.1, 0.35, 0.1, 0.7)
    cr.set_line_width(0.006 * s)
    cr.stroke()
    cr.restore()


def background(cr, x, y, size, radius):
    rounded_rect(cr, x, y, size, size, radius)
    g = cairo.LinearGradient(0, y, 0, y + size)
    g.add_color_stop_rgb(0, 0.20, 0.20, 0.22)
    g.add_color_stop_rgb(1, 0.09, 0.09, 0.10)
    cr.set_source(g)
    cr.fill()


def save(name, draw, size=1024):
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, size, size)
    cr = cairo.Context(surf)
    cr.set_antialias(cairo.ANTIALIAS_BEST)
    draw(cr, size)
    surf.write_to_png(os.path.join(OUT, name))


# Full square icon (Android legacy + general use)
save('lemon.png', lambda cr, s: (background(cr, 0, 0, s, 0.22 * s), draw_lemon(cr, s / 2 - 0.01 * s, s / 2 + 0.02 * s, 0.76 * s)))
# macOS: Apple's grid puts an 824px rounded square inside a 1024 canvas.
save('lemon_mac.png', lambda cr, s: (background(cr, 100, 100, 824, 185), draw_lemon(cr, s / 2 - 10, s / 2 + 20, 620)))
# Android adaptive foreground: keep inside the central safe zone.
save('lemon_fg.png', lambda cr, s: draw_lemon(cr, s / 2, s / 2 + 10, 0.58 * s))
print('icons written to', os.path.abspath(OUT))
