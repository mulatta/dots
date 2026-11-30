#!/usr/bin/env python3
import argparse
import json
import math
from html import escape
from pathlib import Path

HERE = Path(__file__).parent

LIGHT = {
    "surface": "#ffffff",
    "ink": "#191919",
    "ink2": "#666666",
    "grid": "#e7e7e7",
    "axis": "#c2c2c2",
    "muted": "#c2c2c2",
    "s0": "#257de0",
    "s1": "#f47230",
}
DARK = {
    "surface": "#191919",
    "ink": "#efefef",
    "ink2": "#9c9c9c",
    "grid": "#303030",
    "axis": "#474747",
    "muted": "#5c5c5c",
    "s0": "#338ced",
    "s1": "#e76624",
}
STROKES = ("grid", "axis")


def paint(role: str) -> str:
    prop = "stroke" if role in STROKES else "fill"
    return f'{prop}="{LIGHT[role]}" class="{role}"'


def style() -> str:
    def rules(theme: dict[str, str]) -> str:
        return " ".join(
            f".{role}{{{'stroke' if role in STROKES else 'fill'}:{color}}}"
            for role, color in theme.items()
        )

    return (
        f"<style>{rules(LIGHT)} "
        f"@media (prefers-color-scheme: dark) {{ {rules(DARK)} }}</style>"
    )


WIDTH = 760
LABELS = 230
TIP = 70
PLOT = WIDTH - LABELS - TIP - 20
BAR = 14
GAP = 2
BAND_PAD = 14
FONT = "-apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif"


def duration(ms: float) -> str:
    return f"{ms:.0f} ms" if ms < 1000 else f"{ms / 1000:.2f} s"


def ticks(top: float) -> list[float]:
    raw = top / 5
    mag = 10 ** math.floor(math.log10(raw))
    step = next(m * mag for m in (1, 2, 5, 10) if m * mag >= raw)
    return [i * step for i in range(math.ceil(top / step) + 1)]


def tick_label(ms: float, top: float) -> str:
    return f"{ms / 1000:g} s" if top >= 1000 else f"{ms:g} ms"


def bar(x: float, y: float, w: float, color: str) -> str:
    r = min(4, w)
    return (
        f'<path d="M{x:.1f},{y:.1f} h{w - r:.1f} a{r},{r} 0 0 1 {r},{r} '
        f'v{BAR - 2 * r} a{r},{r} 0 0 1 -{r},{r} h-{w - r:.1f} z" '
        f"{paint(color)}/>"
    )


def text(x: float, y: float, s: str, color: str, size: int = 12, **attrs: str) -> str:
    extra = "".join(f' {k.replace("_", "-")}="{v}"' for k, v in attrs.items())
    return (
        f'<text x="{x:.1f}" y="{y:.1f}" {paint(color)} font-size="{size}"'
        f"{extra}>{escape(s)}</text>"
    )


def panel(
    top: float,
    title: str,
    subtitle: str,
    rows: list[tuple[str, list[tuple[float, str]]]],
    legend: list[tuple[str, str]],
) -> tuple[list[str], float]:
    out = [
        text(20, top + 18, title, "ink", 15, font_weight="600"),
        text(20, top + 38, subtitle, "ink2"),
    ]
    y = top + 56
    if legend:
        x = LABELS
        for name, color in legend:
            out.append(
                f'<rect x="{x}" y="{y}" width="12" height="12" rx="2" {paint(color)}/>'
            )
            out.append(text(x + 18, y + 10.5, name, "ink2"))
            x += 18 + 8 * len(name) + 24
        y += 26
    top_ms = max(v for _, bars in rows for v, _ in bars)
    marks = ticks(top_ms)
    scale = PLOT / marks[-1]
    plot_top = y
    for name, bars in rows:
        band = len(bars) * BAR + (len(bars) - 1) * GAP + 2 * BAND_PAD
        mid = y + band / 2
        out.append(text(LABELS - 14, mid + 4, name, "ink", 13, text_anchor="end"))
        by = y + BAND_PAD
        for value, color in bars:
            w = max(value * scale, 1)
            out.append(bar(LABELS, by, w, color))
            out.append(text(LABELS + w + 6, by + BAR - 3, duration(value), "ink"))
            by += BAR + GAP
        y += band
    grid = []
    for m in marks:
        x = LABELS + m * scale
        role = "axis" if m == 0 else "grid"
        grid.append(
            f'<line x1="{x:.1f}" y1="{plot_top}" x2="{x:.1f}" y2="{y}" '
            f'{paint(role)} stroke-width="1"/>'
        )
        grid.append(
            text(x, y + 16, tick_label(m, marks[-1]), "ink2", text_anchor="middle")
        )
    return [*grid, *out], y + 28


def render(data: dict) -> str:
    ifmt, nix = data["ifmt"], data["nix fmt"]
    series = [("ifmt", ifmt), ("nix fmt", nix)]
    series = [(name, rs) for name, rs in series if rs]
    colors = ["s0", "s1"]
    rows = [
        (
            r["name"],
            [(rs[i]["mean"] * 1000, colors[k]) for k, (_, rs) in enumerate(series)],
        )
        for i, r in enumerate(ifmt)
    ]
    legend = [(name, colors[k]) for k, (name, _) in enumerate(series)]
    first, y = panel(
        0,
        "Time to format flake.nix",
        "Mean wall time per case. Shorter is faster.",
        rows,
        legend if len(series) > 1 else [],
    )
    parts = [
        (
            r["name"].replace("`", ""),
            [
                (
                    r["mean"] * 1000,
                    "muted" if "build" in r["name"] else colors[0],
                )
            ],
        )
        for r in data["hit"]
    ]
    second, height = panel(
        y + 12,
        "Parts of a cache hit",
        "On a hit, ifmt skips the gray step. It evaluates and does not build.",
        parts,
        [],
    )
    summary = "; ".join(
        f"{name} {r['name']} {duration(r['mean'] * 1000)}"
        for name, rs in series
        for r in rs
    )
    body = "\n".join([*first, *second])
    height += 24
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{WIDTH}" '
        f'height="{height:.0f}" viewBox="0 0 {WIDTH} {height:.0f}" role="img" '
        f'font-family="{FONT}">\n'
        f"<title>ifmt benchmark</title>\n<desc>{escape(summary)}</desc>\n{style()}\n"
        f'<rect width="100%" height="100%" rx="8" {paint("surface")}/>\n'
        f'<g transform="translate(0 16)">\n{body}\n</g>\n</svg>\n'
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Draw bar charts of bench.py results.")
    parser.add_argument("results", type=Path, nargs="?", default=HERE / "results.json")
    args = parser.parse_args()
    data = json.loads(args.results.read_text())
    (args.results.parent / "results.svg").write_text(render(data))


if __name__ == "__main__":
    main()
