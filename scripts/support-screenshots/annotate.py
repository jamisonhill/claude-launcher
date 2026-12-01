#!/usr/bin/env python3
"""Crop screenshots and add numbered markups for the support articles.

    python3 annotate.py figures.json <raw-dir> <out-dir>

Same look as the OWL — Audio Routing articles (magenta outline plus a numbered
badge; the number matches the step it belongs to). Adapted from
audioRouting/scripts/support-screenshots/annotate.py.

A figure:

    {"out": "tour.png", "src": "main-top", "width": 1600,
     "crop": {"ax": ["OWL — AI Launcher Settings"]}   # or [x0, y0, x1, y1]
     "marks": [{"ax": ["Launch"], "n": 3, "badge": "l"},
               {"box": [x0, y0, x1, y1], "n": 4}]}

`ax` names elements by their exact accessibility label, as recorded in
<src>.ax.txt by capture.sh; the box is the union of all of them. Write
["label", 2] for the second element with that label (top to bottom). `box` is
raw pixels, for things accessibility doesn't report, such as open menus.
badge: where the number sits — tl, tr, bl, br (outside corners), l, r, t, b.
"""
import json
import re
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

MARK = (240, 75, 125)        # the magenta the Mercy Hill KB uses
OUTLINE = 5                  # px at 2x
RADIUS = 14
PAD = 6                      # outline sits this far outside the box
BADGE_R = 24
FONT_PATHS = ["/System/Library/Fonts/SFNSRounded.ttf",
              "/System/Library/Fonts/SFNS.ttf",
              "/System/Library/Fonts/Supplemental/Arial Bold.ttf"]
AX_LINE = re.compile(r'^\s*(\S+) "(.*)" (-?\d+) (-?\d+) (\d+) (\d+)$')


def font(size: int) -> ImageFont.FreeTypeFont:
    for path in FONT_PATHS:
        try:
            f = ImageFont.truetype(path, size)
            try:
                f.set_variation_by_name("Bold")   # SF fonts are variable
            except Exception:
                pass
            return f
        except OSError:
            continue
    return ImageFont.load_default()


class Positions:
    """Accessibility frames recorded with a capture, converted to pixels."""

    def __init__(self, raw: Path, src: str):
        origin = json.loads((raw / f"{src}.origin.json").read_text())
        self.ox, self.oy, self.scale = origin["x"], origin["y"], origin["scale"]
        self.frames: dict[str, list[tuple[int, int, int, int]]] = {}
        path = raw / f"{src}.ax.txt"
        for line in path.read_text().splitlines() if path.exists() else []:
            m = AX_LINE.match(line)
            if m:
                x, y, w, h = map(int, m.groups()[2:])
                self.frames.setdefault(m.group(2), []).append((x, y, w, h))
        for frames in self.frames.values():
            frames.sort(key=lambda f: (f[1], f[0]))

    def box(self, specs) -> list[int]:
        boxes = []
        for spec in specs:
            label, nth = (spec, 1) if isinstance(spec, str) else (spec[0], spec[1])
            found = self.frames.get(label, [])
            if len(found) < nth:
                raise KeyError(f'no element labelled "{label}" (#{nth})')
            x, y, w, h = found[nth - 1]
            boxes.append(((x - self.ox) * self.scale, (y - self.oy) * self.scale,
                          (x + w - self.ox) * self.scale, (y + h - self.oy) * self.scale))
        return [min(b[0] for b in boxes), min(b[1] for b in boxes),
                max(b[2] for b in boxes), max(b[3] for b in boxes)]


def badge_center(box, where, w, h):
    x0, y0, x1, y1 = box
    off = BADGE_R + 4
    spots = {
        "tl": (x0 - off + 8, y0 - off + 8), "tr": (x1 + off - 8, y0 - off + 8),
        "bl": (x0 - off + 8, y1 + off - 8), "br": (x1 + off - 8, y1 + off - 8),
        "l": (x0 - off, (y0 + y1) / 2), "r": (x1 + off, (y0 + y1) / 2),
        "t": ((x0 + x1) / 2, y0 - off), "b": ((x0 + x1) / 2, y1 + off),
    }
    cx, cy = spots.get(where, spots["tl"])
    # Keep the badge inside the image.
    cx = min(max(cx, BADGE_R + 2), w - BADGE_R - 2)
    cy = min(max(cy, BADGE_R + 2), h - BADGE_R - 2)
    return cx, cy


def resolve(spec, pos: Positions):
    """A mark's or crop's box in raw pixels, from `ax` labels or a literal box."""
    if isinstance(spec, dict):
        box = pos.box(spec["ax"])
        grow = spec.get("grow", 0)
        return [box[0] - grow, box[1] - grow, box[2] + grow, box[3] + grow]
    return list(spec)


def render(fig, raw: Path, out: Path):
    src = fig["src"]
    pos = Positions(raw, src)
    im = Image.open(raw / f"{src}.png").convert("RGBA")
    # Flatten onto the dark window color so the page shows no transparent
    # corners or checkerboard in viewers that don't handle alpha well.
    flat = Image.new("RGBA", im.size, (30, 30, 30, 0))
    flat.alpha_composite(im)
    im = flat
    ox, oy = 0, 0
    if fig.get("crop"):
        crop = resolve(fig["crop"], pos)
        crop = [max(0, crop[0]), max(0, crop[1]), min(im.width, crop[2]), min(im.height, crop[3])]
        ox, oy = crop[0], crop[1]
        im = im.crop(tuple(crop))
    draw = ImageDraw.Draw(im)
    label = font(30)
    w, h = im.size
    boxes = []
    for mark in fig.get("marks", []):
        x0, y0, x1, y1 = resolve({"ax": mark["ax"], "grow": mark.get("grow", 0)} if "ax" in mark else mark["box"], pos)
        box = (x0 - ox - PAD, y0 - oy - PAD, x1 - ox + PAD, y1 - oy + PAD)
        box = (max(box[0], OUTLINE), max(box[1], OUTLINE),
               min(box[2], w - OUTLINE), min(box[3], h - OUTLINE))
        boxes.append((box, mark))
        draw.rounded_rectangle(box, radius=RADIUS, outline=MARK, width=OUTLINE)
    # Badges last, so no outline is drawn over a number.
    for box, mark in boxes:
        cx, cy = badge_center(box, mark.get("badge", "tl"), w, h)
        draw.ellipse((cx - BADGE_R, cy - BADGE_R, cx + BADGE_R, cy + BADGE_R),
                     fill=MARK, outline=(255, 255, 255), width=3)
        text = str(mark["n"])
        tb = draw.textbbox((0, 0), text, font=label)
        draw.text((cx - (tb[0] + tb[2]) / 2, cy - (tb[1] + tb[3]) / 2), text,
                  font=label, fill=(255, 255, 255))
    if fig.get("width") and im.width > fig["width"]:
        ratio = fig["width"] / im.width
        im = im.resize((fig["width"], round(im.height * ratio)), Image.LANCZOS)
    out.mkdir(parents=True, exist_ok=True)
    im.save(out / fig["out"], optimize=True)


def main() -> int:
    if len(sys.argv) != 4:
        print(__doc__)
        return 2
    figures = json.loads(Path(sys.argv[1]).read_text())
    raw, out = Path(sys.argv[2]), Path(sys.argv[3])
    failed = 0
    for fig in figures:
        try:
            render(fig, raw, out)
        except (FileNotFoundError, KeyError) as error:
            # One bad figure shouldn't stop the rest of the set.
            print(f"skipped {fig['out']}: {error}")
            failed += 1
    print(f"{len(figures) - failed} of {len(figures)} figures → {out}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
