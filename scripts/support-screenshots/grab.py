#!/usr/bin/env python3
"""Capture the launcher's windows into one image, without the desktop.

    python3 grab.py <ui-binary> <pid> <out.png> [title-substring]

Each on-screen window of that process is captured on its own (screencapture -l, no
shadow) and pasted at its real position, front-most on top. That way an open
context menu or sheet lands where it was on screen, but nothing from other
apps can leak into a support screenshot.

With a title substring, only layer-0 windows whose title contains it are kept
(menus and popovers, layer > 0, are always kept).
"""
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

SCALE = 2  # Retina captures are 2 px per point


def write_origin(out: Path, x: int, y: int) -> None:
    """Screen point of the image's top-left, so annotate.py can turn the
    accessibility positions recorded with it into pixels."""
    import json
    out.with_suffix(".origin.json").write_text(json.dumps({"x": x, "y": y, "scale": SCALE}))


def grab_region(main_win, menus, out: Path) -> int:
    wid, x, y, w, h, _ = main_win
    with tempfile.TemporaryDirectory() as tmp:
        screen = Path(tmp) / "screen.png"
        subprocess.run(["screencapture", "-x", "-R", f"{x},{y},{w},{h}", str(screen)], check=True)
        im = Image.open(screen).convert("RGBA")
        # A plain rounded rectangle for the window's corners. The window's own
        # alpha can't be used: the translucent sidebar leaves holes in it.
        from PIL import ImageDraw
        alpha = Image.new("L", im.size, 0)
        draw = ImageDraw.Draw(alpha)
        draw.rounded_rectangle((0, 0, im.width - 1, im.height - 1), radius=26 * SCALE // 2, fill=255)
        # Menus are opaque wherever they sit, even over the window's corners.
        for _, mx, my, mw, mh, _ in menus:
            draw.rectangle(((mx - x) * SCALE, (my - y) * SCALE,
                            (mx - x + mw) * SCALE, (my - y + mh) * SCALE), fill=255)
        im.putalpha(alpha)
        out.parent.mkdir(parents=True, exist_ok=True)
        im.save(out)
    write_origin(out, x, y)
    print(out, im.size)
    return 0


def main() -> int:
    if len(sys.argv) < 4:
        print(__doc__)
        return 2
    ui, pid, out = sys.argv[1], sys.argv[2], Path(sys.argv[3])
    want = sys.argv[4] if len(sys.argv) > 4 else None

    rows = []
    for line in subprocess.run([ui, "windows", pid], capture_output=True, text=True).stdout.splitlines():
        parts = line.split(" ", 6)
        wid, x, y, w, h, layer = map(int, parts[:6])
        title = parts[6] if len(parts) > 6 else ""
        if layer == 0 and want and want not in title:
            continue
        rows.append((wid, x, y, w, h, layer))
    if not rows:
        print("no launcher windows on screen")
        return 1

    # With a menu open, capturing each window by itself doesn't work: a menu
    # captured alone comes back as the window behind it. Capture the screen
    # area instead. The app is in front, so only its own window and menus
    # are there; the window's own capture supplies the rounded-corner alpha.
    menus = [r for r in rows if r[5] > 0]
    mains = [r for r in rows if r[5] == 0]
    if menus and mains:
        return grab_region(max(mains, key=lambda r: r[3] * r[4]), menus, out)

    # Front-to-back from the window server; paste back-to-front.
    rows.reverse()
    minx = min(r[1] for r in rows); miny = min(r[2] for r in rows)
    maxx = max(r[1] + r[3] for r in rows); maxy = max(r[2] + r[4] for r in rows)
    canvas = Image.new("RGBA", ((maxx - minx) * SCALE, (maxy - miny) * SCALE), (0, 0, 0, 0))
    with tempfile.TemporaryDirectory() as tmp:
        for wid, x, y, w, h, layer in rows:
            shot = Path(tmp) / f"{wid}.png"
            # Could fail if the window closed between listing and capture;
            # the rest of the set is still worth having.
            if subprocess.run(["screencapture", "-x", "-o", f"-l{wid}", str(shot)]).returncode != 0:
                continue
            im = Image.open(shot).convert("RGBA")
            pos = ((x - minx) * SCALE, (y - miny) * SCALE)
            # A sheet or alert captured on its own comes back as its whole
            # parent window with the sheet drawn on it. Pasting that at the
            # sheet's own origin made a second, offset copy of the window, so
            # put it where the parent is instead.
            if im.size != (w * SCALE, h * SCALE):
                parent = next((r for r in rows if r[5] == 0 and (r[3] * SCALE, r[4] * SCALE) == im.size), None)
                if parent:
                    pos = ((parent[1] - minx) * SCALE, (parent[2] - miny) * SCALE)
            canvas.alpha_composite(im, pos)
    out.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out)
    write_origin(out, minx, miny)
    print(out, canvas.size)
    return 0


if __name__ == "__main__":
    sys.exit(main())
