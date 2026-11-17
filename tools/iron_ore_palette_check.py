"""Checks a carrying sheet (res://sprites/main_character_carrying_<name>.png: iron_ore by default, or charcoal, clay ...) against the player's palette source groups (res://data/player_palette.tres)
and writes res://tools/<name>_palette_check.png: every opaque colour of the sheet as a swatch with its hex, its pixel count, the frames it sits in
and what it is (the hat / pants source colour, a colour the walk sheet already has, or new with the iron ore), plus every colour that is NEAR a
hat / pants source colour without being it (a likely export mismatch). Prints the same as text.

    python tools/iron_ore_palette_check.py [iron_ore|charcoal|clay]          (needs Pillow)
"""
import os
import sys
import re
from collections import Counter, defaultdict

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPR = os.path.join(ROOT, "sprites")
NEAR = 40
NAME = sys.argv[1] if len(sys.argv) > 1 else "iron_ore"  # which carrying sheet: iron_ore, charcoal, clay
# (the largest per-channel difference that still counts as "near" is NEAR)


def hexof(c):
    return "#%02x%02x%02x" % c[:3]


def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def source_groups():
    text = open(os.path.join(ROOT, "data", "player_palette.tres"), encoding="utf-8").read()
    out = {}
    for key in ("hat_hex", "pants_hex", "hat_alias_hex", "pants_alias_hex"):
        m = re.search(key + r' = PackedStringArray\((.*?)\)', text)
        out[key] = re.findall(r'"(#[0-9a-fA-F]{6})"', m.group(1)) if m else []
    return out


def colours(path):
    im = Image.open(path).convert("RGBA")
    cell = 32 if im.height == 32 else 16
    count = Counter()
    frames = defaultdict(set)
    for y in range(im.height):
        for x in range(im.width):
            p = im.getpixel((x, y))
            if p[3] > 0:
                count[hexof(p)] += 1
                frames[hexof(p)].add(x // cell)
    return count, frames


def main():
    groups = source_groups()
    sources = set(h.lower() for k in ("hat_hex", "pants_hex") for h in groups[k])
    stone, frames = colours(os.path.join(SPR, "main_character_carrying_%s.png" % NAME))
    walk, _ = colours(os.path.join(SPR, "main_character_walk.png"))
    stone_sheet, _ = colours(os.path.join(SPR, "main_character_carrying_stone.png"))
    for k in stone_sheet:
        walk[k] += 1  # (a colour the stone sheet already has counts as an existing body colour)
    lines = ["hat / pants source colours (data/player_palette.tres): %s" % ", ".join(sorted(sources))]
    rows = []
    mismatches = []
    for hx, n in stone.most_common():
        if hx in sources:
            what = "HAT / PANTS source colour"
        else:
            near = [] if hx in walk else [s for s in sources if max(abs(a - b) for a, b in zip(rgb(hx), rgb(s))) <= NEAR]
            if near:
                what = "NEAR %s: a possible export mismatch" % near[0]
                mismatches.append((hx, n, sorted(frames[hx])))
            elif hx in walk:
                what = "body colour of the walk sheet"
            else:
                what = "new with the iron ore"
        rows.append((hx, n, sorted(frames[hx]), what))
        lines.append("  %s  %4d px  frames %s  %s" % (hx, n, sorted(frames[hx]), what))
    im0 = Image.open(os.path.join(SPR, "main_character_carrying_%s.png" % NAME)).convert("RGBA")
    for hx, n, fr in mismatches:
        where = [(x // 32, x % 32, y) for y in range(im0.height) for x in range(im0.width) if im0.getpixel((x, y))[3] > 0 and hexof(im0.getpixel((x, y))) == hx]
        lines.append("  off-colour %s at (frame, x, y): %s" % (hx, where[:12]))
    lines.append("mismatches: %s" % (mismatches if mismatches else "none: every hat / pants pixel is exactly the source colour"))
    print("\n".join(lines))
    sw, rh = 24, 30
    im = Image.new("RGB", (620, 30 + rh * (len(rows) + 2)), (66, 68, 79))
    d = ImageDraw.Draw(im)
    f = ImageFont.load_default()
    d.text((8, 6), "carrying_%s vs the player's palette (hat / pants source: %s)" % (NAME, ", ".join(sorted(sources))), fill=(255, 255, 255), font=f)
    for i, (hx, n, fr, what) in enumerate(rows):
        y = 28 + i * rh
        d.rectangle([8, y, 8 + sw, y + sw - 4], fill=rgb(hx), outline=(0, 0, 0))
        d.text((44, y + 2), "%s  %d px  frames %s" % (hx, n, fr), fill=(255, 255, 255), font=f)
        d.text((260, y + 2), what, fill=(255, 220, 120) if "NEAR" in what else (200, 230, 200), font=f)
    d.text((8, 28 + len(rows) * rh + 6), "mismatches: %s" % ("none" if not mismatches else ", ".join(m[0] for m in mismatches)), fill=(255, 255, 255), font=f)
    im.save(os.path.join(ROOT, "tools", "%s_palette_check.png" % NAME))


main()
