#!/usr/bin/env python3
"""A throwaway COPY of the project with a bigger map, for measuring. The real project is never edited.

    python tools/scale_test/make_copy.py 4        # area factor 1, 2, 4, 8 or 16

Why a copy: the generator (IslandGen.build_island) takes a land size, but the game around it does not: the 20 x 20 cell land square and its 640 px edge are written as literals in many
scripts (placement, trees, landing, the interiors' parking place). Those literals are substituted in the copy. The copy also gets timing wrappers round the per-frame functions and the
job / path functions (tools/scale_test/prof.gd). 1x is the area of the map a player gets today (38 x 38 cells: a 20 x 20 land square in a 9-cell ring of sea); a factor multiplies the
whole area, the ring stays 9 cells, so bigger maps are mostly land. Object counts that are fixed numbers today (trees, boulders, clay, bushes, grass, loose stones) are multiplied by
the land area so a big map is as full as today's (measure.gd does the exported ones, this file the generator's).
"""
import json
import math
import os
import re
import shutil
import stat
import sys
import tempfile

PROJECT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ROOT = os.path.join(tempfile.gettempdir(), "colony_scale")
MARGIN = 9
PRESENT_SIDE = 38


def geometry(factor):
    total = int(round(PRESENT_SIDE * math.sqrt(factor)))
    side = total - 2 * MARGIN
    return {"factor": factor, "total_side": total, "land_side": side, "land_px": side * 32, "cells": total * total, "land_ratio": side * side / 400.0}


def substitutions(g):
    side, px, r = g["land_side"], g["land_px"], g["land_ratio"]
    far = px + 1760
    n = lambda v: max(1, int(round(v * r)))
    # (file or "*", old, new, must match)
    return [
        ("*", "Rect2(0, 0, 640, 640)", "Rect2(0, 0, %d, %d)" % (px, px), True),
        ("island_gen.gd", '"land_rect": Rect2i(0, 0, 20, 20),', '"land_rect": Rect2i(0, 0, %d, %d),' % (side, side), True),
        ("island_gen.gd", '"boulder_min": 3,', '"boulder_min": %d,' % n(3), True),
        ("island_gen.gd", '"boulder_max": 6,', '"boulder_max": %d,' % n(6), True),
        ("island_gen.gd", '"clay_min": 8,', '"clay_min": %d,' % n(8), True),
        ("island_gen.gd", '"clay_max": 12,', '"clay_max": %d,' % n(12), True),
        ("landing_sites.gd", "const LAND_RECT: Rect2i = Rect2i(0, 0, 20, 20)", "const LAND_RECT: Rect2i = Rect2i(0, 0, %d, %d)" % (side, side), True),
        ("tree_scatter.gd", "rng.randf_range(40.0, 600.0), rng.randf_range(80.0, 610.0)", "rng.randf_range(40.0, %.1f), rng.randf_range(80.0, %.1f)" % (px - 40, px - 30), True),
        ("tree_scatter.gd", "clampi(int(round(grove_total / 5.0)), 1, 5)", "clampi(int(round(grove_total / 5.0)), 1, %d)" % n(5), True),
        ("game_start.gd", "rng.randf_range(24.0, 616.0), rng.randf_range(32.0, 616.0)", "rng.randf_range(24.0, %.1f), rng.randf_range(32.0, %.1f)" % (px - 24, px - 24), True),
        # (today's player gets the 9-cell ring; the fixed start's own 5 is replaced by it)
        ("game_start.gd", "LANDING_MARGIN if not landing_site.is_empty() else 5)", "LANDING_MARGIN)", True),
        ("island_fit.gd", "<= 640.0", "<= %.1f" % px, True),
        ("logistics.gd", "const WALK_RECT: Rect2 = Rect2(2, 16, 636, 624)", "const WALK_RECT: Rect2 = Rect2(2, 16, %d, %d)" % (px - 4, px - 16), True),
        # the rooms of buildings and the mine are parked off the map's right edge
        ("building_interior.gd", "const FIRST_ORIGIN: Vector2 = Vector2(2400, 0)", "const FIRST_ORIGIN: Vector2 = Vector2(%d, 0)" % far, True),
        ("mine_interior.gd", "const ORIGIN: Vector2 = Vector2(2400.0, 1400.0)", "const ORIGIN: Vector2 = Vector2(%d.0, 1400.0)" % far, True),
    ]


# Functions timed besides every top-level _process / _physics_process / _draw: (file, function, returns a value)
TIMED = [
    ("colonist.gd", "_path_to", True), ("colonist_order_ai.gd", "tick", False), ("colonist_order_ai.gd", "go", True), ("job_board.gd", "pick_for", True),
    ("footprints.gd", "base_rects", True), ("footprints.gd", "path_around", True), ("logistics.gd", "travel_cost", True), ("water_layer.gd", "_ambient", False), ("water_layer.gd", "_ocean_ambient", False), ("character_animator.gd", "pose", False), ("character_animator.gd", "work_cycle", True),
    ("water_map.gd", "route", True),
    ("colonist.gd", "_start_wander", False), ("colonist.gd", "_can_stand_at", True), ("colonist.gd", "_schedule_tick", False), ("ground_placement.gd", "find_free_ground_near", True),
    ("interaction.gd", "_candidates", True), ("interaction.gd", "_water_cell", True), ("colonist_order_ai.gd", "try_take_work", True),
    ("nav_grid.gd", "route", True), ("nav_grid.gd", "corner_route", True), ("nav_grid.gd", "fine_route", True), ("walk_route.gd", "ask", True), ("walk_route.gd", "keep", True),
]


def split_params(text):
    names, depth, cur = [], 0, ""
    for ch in text + ",":
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        if ch == "," and depth == 0:
            if cur.strip():
                names.append(re.split(r"[:=]", cur.strip())[0].strip())
            cur = ""
        else:
            cur += ch
    return names


def wrap(source, file_name, func, returns):
    m = re.search(r"^(static )?func %s\((.*)\)( -> [\w\[\]]+)?:[ \t]*$" % re.escape(func), source, re.M)
    if not m:
        return source, False
    static, params, ret = m.group(1) or "", m.group(2), m.group(3) or ""
    inner = "_sp_" + func.lstrip("_")
    source = source[:m.start()] + "%sfunc %s(%s)%s:" % (static, inner, params, ret) + source[m.end():]
    call = "%s(%s)" % (inner, ", ".join(split_params(params)))
    body = ["", "%sfunc %s(%s)%s:" % (static, func, params, ret), "\tvar _sp_t: int = Time.get_ticks_usec()"]
    body.append("\tvar _sp_r = %s" % call if returns else "\t%s" % call)
    body.append('\tScaleProf.add("%s.%s", Time.get_ticks_usec() - _sp_t)' % (file_name[:-3], func))
    if returns:
        body.append("\treturn _sp_r")
    return source.rstrip("\n") + "\n" + "\n".join(body) + "\n", True


def remove(path):
    """Deletes a copy (only ever one under ROOT in the temp folder)."""
    if not os.path.abspath(path).startswith(ROOT + os.sep) or not os.path.isdir(path):
        return

    def writable(func, p, _info):
        os.chmod(p, stat.S_IWRITE)
        func(p)

    shutil.rmtree(path, onerror=writable)


def make(factor, log=print):
    g = geometry(factor)
    dst = os.path.join(ROOT, "area%d" % factor)
    remove(dst)
    plain = shutil.ignore_patterns(".git", ".claude", "__pycache__", "results", "*.stackdump")

    def ignore(folder, names):
        # (the editor's own state is not needed to run the game)
        skip = set(plain(folder, names))
        if os.path.basename(folder) == ".godot":
            skip.add("editor")
        return skip

    shutil.copytree(PROJECT, dst, ignore=ignore, copy_function=shutil.copyfile)
    scripts = os.path.join(dst, "scripts")
    texts = {}
    for name in os.listdir(scripts):
        if name.endswith(".gd"):
            with open(os.path.join(scripts, name), "rb") as f:
                texts[name] = f.read().decode("utf-8").replace("\r\n", "\n")
    counts = []
    for target, old, new, must in substitutions(g):
        n = 0
        for name in texts:
            if target == "*" and name == "game_clock.gd":
                continue
            if target in ("*", name):
                n += texts[name].count(old)
                texts[name] = texts[name].replace(old, new)
        counts.append((target, old, n))
        if must and n == 0:
            raise SystemExit("substitution matched nothing: %s: %s" % (target, old))
    timed = []
    wanted = {}
    for file_name, func, returns in TIMED:
        wanted.setdefault(file_name, []).append((func, returns))
    for name in texts:
        if name == "game_clock.gd":
            continue
        todo = list(wanted.get(name, []))
        for func in ("_process", "_physics_process", "_draw"):
            if re.search(r"^func %s\(" % func, texts[name], re.M):
                todo.append((func, False))
        done = False
        for func, returns in todo:
            texts[name], ok = wrap(texts[name], name, func, returns)
            if ok:
                done = True
                timed.append("%s.%s" % (name[:-3], func))
            elif (func, returns) in wanted.get(name, []):
                raise SystemExit("function to time not found: %s %s" % (name, func))
        if done:
            texts[name], n = re.subn(r"^(extends [^\n]+)$", r'\1\nconst ScaleProf = preload("res://tools/scale_test/prof.gd")', texts[name], count=1, flags=re.M)
            if n != 1:
                raise SystemExit("no extends line in %s" % name)
    for name, text in texts.items():
        with open(os.path.join(scripts, name), "wb") as f:
            f.write(text.encode("utf-8"))
    # (its own user:// folder: nothing of the real game's data is touched)
    cfg = os.path.join(dst, "project.godot")
    with open(cfg, "rb") as f:
        text = f.read().decode("utf-8")
    assert text.count('config/name="Colony Game"') == 1
    with open(cfg, "wb") as f:
        f.write(text.replace('config/name="Colony Game"', 'config/name="ColonyScale"').encode("utf-8"))
    g.update({"path": dst, "substitutions": [{"file": t, "old": o, "matches": n} for t, o, n in counts], "timed": sorted(timed)})
    log("copy for %dx: %d x %d cells (land square %d), %s; %d literals substituted, %d functions timed" % (
        factor, g["total_side"], g["total_side"], g["land_side"], dst, sum(c[2] for c in counts), len(timed)))
    return g


if __name__ == "__main__":
    info = make(int(sys.argv[1]))
    print(json.dumps(info, indent=1))
