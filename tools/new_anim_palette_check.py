"""Checks the 11 farm / kitchen action sheets (res://sprites/main_character_<till|sow|water|harvest|thresh|scoop|pour|spark|knead|grind_in|grind>.png) against the player's palette source groups (res://data/player_palette.tres)
and writes res://tools/new_anim_palette_check.png: every opaque colour of the sheet as a swatch with its hex, its pixel count, the frames it sits in
and what it is (the hat / pants source colour, a colour the walk sheet already has, or new with the stone), plus every colour that is NEAR a
hat / pants source colour without being it (a likely export mismatch). Prints the same as text.

    python tools/new_anim_palette_check.py          (needs Pillow)
"""
import os
import re
from collections import Counter, defaultdict

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPR = os.path.join(ROOT, "sprites")
NEAR = 40  # the largest per-channel difference that still counts as "near"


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


NAMES = ["till", "sow", "water", "harvest", "thresh", "scoop", "pour", "spark", "knead", "grind_in", "grind"]
OLD = ["walk", "chop", "digging", "hammer", "pulling_grass", "asleep", "carrying_axe", "carrying_shovel", "carrying_hammer", "carrying_plank", "carrying_hoe",
       "carrying_seed_bag", "carrying_bucket", "carrying_dough", "carrying_flour_bag", "carrying_stone", "carrying_wheat", "carrying_fire_starter", "carrying_sicklel"]


def main():
    groups = source_groups()
    sources = set(h.lower() for k in ("hat_hex", "pants_hex") for h in groups[k])
    old = set()
    for n in OLD:
        p = os.path.join(SPR, "main_character_%s.png" % n)
        if os.path.exists(p):
            old |= set(colours(p)[0].keys())
    lines = ["hat / pants source colours (data/player_palette.tres): %s" % ", ".join(sorted(sources))]
    rows = []
    mismatches = []
    for name in NAMES:
        cnt, frames = colours(os.path.join(SPR, "main_character_%s.png" % name))
        for hx, n in cnt.most_common():
            if hx in sources:
                what = "HAT / PANTS source colour"
            else:
                near = [s for s in sources if max(abs(a - b) for a, b in zip(rgb(hx), rgb(s))) <= NEAR]
                if near:
                    what = "NEAR %s: a possible export mismatch" % near[0]
                    mismatches.append((name, hx, n, sorted(frames[hx])))
                elif hx in old:
                    what = "colour of the older sheets"
                else:
                    what = "NEW colour (not hat / pants: an effect or a tool)"
            rows.append((name, hx, n, sorted(frames[hx]), what))
            lines.append("  %-9s %s  %4d px  frames %s  %s" % (name, hx, n, sorted(frames[hx]), what))
    lines.append("mismatches (hat / pants shades that are not exactly the source colour): %s" % (mismatches if mismatches else "none"))
    print(chr(10).join(lines))
    sw, rh = 20, 18
    im = Image.new("RGB", (760, 30 + rh * (len(rows) + 2)), (66, 68, 79))
    d = ImageDraw.Draw(im)
    f = ImageFont.load_default()
    d.text((8, 6), "new action sheets vs the player's palette (hat / pants source: %s)" % ", ".join(sorted(sources)), fill=(255, 255, 255), font=f)
    for i, (name, hx, n, fr, what) in enumerate(rows):
        y = 28 + i * rh
        d.rectangle([8, y, 8 + sw, y + rh - 4], fill=rgb(hx), outline=(0, 0, 0))
        d.text((38, y + 1), "%s  %s  %d px  frames %s" % (name, hx, n, fr), fill=(255, 255, 255), font=f)
        d.text((400, y + 1), what, fill=(255, 220, 120) if "NEAR" in what or "NEW" in what else (200, 230, 200), font=f)
    d.text((8, 28 + len(rows) * rh + 6), "mismatches: %s" % ("none" if not mismatches else ", ".join(m[1] for m in mismatches)), fill=(255, 255, 255), font=f)
    im.save(os.path.join(ROOT, "tools", "new_anim_palette_check.png"))


main()
