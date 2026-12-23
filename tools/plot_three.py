#!/usr/bin/env python3
"""Grouped-bar SVG for three solvers (C++, Rust, Blood).

Usage:
  python3 tools/plot_three.py results.csv out.svg [title]

CSV columns: instance,family,cpp_s,rust_s,blood_s,cpp_rc,rust_rc,blood_rc
(blank or non-numeric time = timeout/unsolved; drawn as a hatched
full-height bar with the rc label).

Standard library only, like the site's other generator.
"""

import csv
import math
import sys

COLORS = [
    ("cpp_s", "C++ upstream", "#5470c6"),
    ("rust_s", "Rust rewrite", "#ee6666"),
    ("blood_s", "Blood rewrite", "#3ba272"),
]


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def fmt(t):
    if t >= 10:
        return f"{t:.1f}s"
    if t >= 1:
        return f"{t:.2f}s"
    return f"{t * 1000:.0f}ms"


def main():
    src, out = sys.argv[1], sys.argv[2]
    title = sys.argv[3] if len(sys.argv) > 3 else "CaDiCaL: C++ vs Rust vs Blood"
    rows = list(csv.DictReader(open(src)))

    width, left, right, top, bottom = 960, 90, 30, 70, 150
    plot_w = width - left - right
    n = len(rows)
    group_w = plot_w / max(n, 1)
    bar_w = group_w * 0.24

    times = []
    for r in rows:
        for col, _, _ in COLORS:
            try:
                v = float(r[col])
                if v > 0:
                    times.append(v)
            except (ValueError, KeyError):
                pass
    lo = min(times) if times else 0.001
    hi = max(times) if times else 1.0
    # log scale from one decade below the minimum to one above the max
    ymin = 10 ** math.floor(math.log10(lo))
    ymax = 10 ** math.ceil(math.log10(hi))
    height = 420
    plot_h = height - top - bottom

    def y_of(t):
        frac = (math.log10(t) - math.log10(ymin)) / (math.log10(ymax) - math.log10(ymin))
        return top + plot_h * (1 - frac)

    svg = []
    svg.append(
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
        f'viewBox="0 0 {width} {height}" font-family="system-ui, sans-serif" font-size="12">'
    )
    svg.append(f'<rect width="{width}" height="{height}" fill="#ffffff"/>')
    svg.append(
        f'<text x="{width / 2}" y="28" text-anchor="middle" font-size="17" '
        f'font-weight="600">{esc(title)}</text>'
    )
    # legend
    lx = left
    for _, label, color in COLORS:
        svg.append(f'<rect x="{lx}" y="42" width="12" height="12" fill="{color}"/>')
        svg.append(f'<text x="{lx + 17}" y="53">{esc(label)}</text>')
        lx += 170

    # horizontal grid lines per decade
    decade = ymin
    while decade <= ymax:
        y = y_of(decade)
        svg.append(
            f'<line x1="{left}" y1="{y:.1f}" x2="{left + plot_w}" y2="{y:.1f}" '
            f'stroke="#e5e5e5" stroke-width="1"/>'
        )
        svg.append(
            f'<text x="{left - 8}" y="{y + 4:.1f}" text-anchor="end" fill="#555">'
            f"{fmt(decade)}</text>"
        )
        decade *= 10

    svg.append(
        f'<text x="22" y="{top + plot_h / 2}" transform="rotate(-90 22 {top + plot_h / 2})" '
        f'text-anchor="middle" fill="#333">wall time, log scale (lower is better)</text>'
    )

    for gi, r in enumerate(rows):
        gx = left + group_w * gi + group_w / 2
        for si, (col, _, color) in enumerate(COLORS):
            x = gx + (si - 1) * bar_w - bar_w / 2
            raw = r.get(col, "").strip()
            try:
                t = float(raw)
            except ValueError:
                t = 0.0
            rc = r.get(col.replace("_s", "_rc"), "").strip()
            if t <= 0:
                # timeout/unsolved: hatched full-height marker
                svg.append(
                    f'<rect x="{x:.1f}" y="{top}" width="{bar_w:.1f}" height="{plot_h}" '
                    f'fill="url(#hatch)" stroke="#999" stroke-width="0.5" opacity="0.6">'
                    f"<title>{esc(r['instance'])} {col}: timeout rc={esc(rc)}</title></rect>"
                )
                continue
            y = y_of(t)
            svg.append(
                f'<rect x="{x:.1f}" y="{y:.1f}" width="{bar_w:.1f}" '
                f'height="{top + plot_h - y:.1f}" fill="{color}">'
                f"<title>{esc(r['instance'])} {col}: {t:.4f}s rc={esc(rc)}</title></rect>"
            )
        name = r["instance"].split("/")[-1]
        svg.append(
            f'<text x="{gx:.1f}" y="{top + plot_h + 14}" text-anchor="end" '
            f'transform="rotate(-35 {gx:.1f} {top + plot_h + 14})" fill="#333">'
            f"{esc(name)}</text>"
        )

    svg.append(
        f'<line x1="{left}" y1="{top + plot_h}" x2="{left + plot_w}" '
        f'y2="{top + plot_h}" stroke="#999"/>'
    )
    svg.append(
        f'<text x="{left}" y="{height - 12}" fill="#666">Hatched full-height bars '
        f"are timeouts (60 s) or unsolved runs; hover a bar for exact times.</text>"
    )
    svg.append(
        '<defs><pattern id="hatch" width="6" height="6" patternTransform="rotate(45)" '
        'patternUnits="userSpaceOnUse"><rect width="6" height="6" fill="#f2f2f2"/>'
        '<line x1="0" y1="0" x2="0" y2="6" stroke="#aaa" stroke-width="2"/></pattern></defs>'
    )
    svg.append("</svg>")
    open(out, "w").write("\n".join(svg) + "\n")
    print(f"wrote {out} ({n} instances, {len(times)} timed bars)")


if __name__ == "__main__":
    main()
