#!/usr/bin/env python3
"""Turns results/*.json into the markdown tables of REPORT.md.

    python tools/scale_test/summarize.py            prints the tables
    python tools/scale_test/summarize.py --into     rewrites the part of REPORT.md between the TABLES markers
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
RESULTS = os.path.join(HERE, "results")
AREAS = [1, 2, 4, 8, 16]
JOBS = [0, 100, 1000, 5000]
COLONISTS = [5, 20, 50, 100, 200]


def load(name):
    try:
        with open(os.path.join(RESULTS, name + ".json"), encoding="utf-8") as f:
            return json.load(f)
    except OSError:
        return None


def data(name):
    r = load(name)
    return r["data"] if r and r.get("ok") else None


def num(v, digits=None):
    if v is None:
        return "-"
    if isinstance(v, str):
        return v
    if digits is None:
        digits = 0 if abs(v) >= 100 else (1 if abs(v) >= 10 else (2 if abs(v) >= 1 else 3))
    return ("{:,.%df}" % digits).format(v)


def table(head, rows):
    out = ["| " + " | ".join(head) + " |", "|" + "|".join(["---"] + ["--:"] * (len(head) - 1)) + "|"]
    out += ["| " + " | ".join(r) + " |" for r in rows]
    return "\n".join(out)


def get(d, *path):
    for p in path:
        if d is None:
            return None
        d = d.get(p) if isinstance(d, dict) else None
    return d


def per_area(label, fn, digits=None):
    return [label] + [num(fn(a), digits) for a in AREAS]


def failures():
    out = []
    for name in sorted(os.listdir(RESULTS)):
        if not name.endswith(".json") or name.startswith("copy_"):
            continue
        r = load(name[:-5])
        if not r.get("ok"):
            out.append("- `%s`: no result%s. Last output: `%s`" % (r["name"], " (timed out)" if r.get("timed_out") else "", " / ".join(r.get("tail", [])[-3:])[:300]))
        elif r.get("script_errors"):
            out.append("- `%s`: measured, with %d script error line(s): %s" % (r["name"], r["script_errors"], "; ".join(r.get("first_errors", []))[:300]))
    return out


def build():
    """(Part A tables, Part B tables)"""
    head = ["Measure"] + ["%dx" % a for a in AREAS]
    out = []
    g = {a: data("gen_a%d" % a) for a in AREAS}
    out.append("### A1-A2. Map, generation and memory (headless)\n")
    out.append(table(head, [
        ["map cells (total)"] + [get(g[a], "counts", "map") or "-" for a in AREAS],
        per_area("cells", lambda a: get(g[a], "counts", "cells"), 0),
        per_area("land cells", lambda a: get(g[a], "counts", "land_cells"), 0),
        per_area("trees", lambda a: get(g[a], "counts", "trees"), 0),
        per_area("scene nodes", lambda a: get(g[a], "counts", "nodes"), 0),
        per_area("island generator alone, ms", lambda a: get(g[a], "island_gen_ms")),
        per_area("build the whole world, ms (add to tree)", lambda a: get(g[a], "enter_tree_ms")),
        per_area("first 6 frames after it, ms", lambda a: get(g[a], "first_frames_ms")),
        per_area("static memory added by the world, MB", lambda a: get(g[a], "mem_world_added_mb")),
        per_area("static memory in use, MB", lambda a: get(g[a], "mem_world_mb")),
    ]))
    r = {a: data("render_a%d" % a) for a in AREAS}
    out.append("\n### A3. Drawing (quiet window, 480 x 270 world shown at 2x, vsync off; the player stands at the settlement)\n")
    rows = []
    for key, label in (("still", "camera still"), ("moving", "camera moving"), ("still, water layer not updating", "still, water layer's per-frame work off"), ("still, water layer hidden", "still, water not drawn or updated")):
        rows.append(per_area("**%s**: frame ms (mean)" % label, lambda a: get(r[a], "render", key, "frame_ms", "mean")))
        rows.append(per_area("%s: frames per second" % label, lambda a: get(r[a], "render", key, "fps"), 0))
        rows.append(per_area("%s: frame ms, 95th percentile" % label, lambda a: get(r[a], "render", key, "frame_ms", "p95")))
    rows.append(per_area("render CPU ms (still)", lambda a: get(r[a], "render", "still", "render_cpu_ms")))
    rows.append(per_area("render GPU ms (still)", lambda a: get(r[a], "render", "still", "render_gpu_ms")))
    rows.append(per_area("draw calls (still)", lambda a: get(r[a], "render", "still", "draw_calls"), 0))
    rows.append(per_area("video memory, MB", lambda a: get(r[a], "render", "video_mb")))
    for key in ("water_layer._ocean_ambient", "water_layer._ambient", "water_layer._draw", "interaction._process", "hover_names._process", "tree_blocker._process"):
        rows.append(per_area("`%s` ms per frame" % key, lambda a: (get(r[a], "render", "still", "timed", key) or [None])[0]))
    out.append(table(head, rows))
    p = {a: data("path_a%d" % a) for a in AREAS}
    out.append("\n### A4. Pathfinding (headless). Times are for the whole batch, in ms\n")
    rows = [per_area("routing grid points (16 px)", lambda a: get(p[a], "paths", "astar_points"), 0), per_area("routing grid build, ms", lambda a: get(p[a], "paths", "astar_build_ms")),
            per_area("obstacle rectangles", lambda a: get(p[a], "paths", "obstacles"), 0), per_area("long query: mean straight distance, cells", lambda a: get(p[a], "paths", "long_mean_cells")),
            per_area("short query: mean straight distance, cells", lambda a: get(p[a], "paths", "short_mean_cells"))]
    for size in ("short", "long"):
        for n in (1, 10, 100, 1000):
            rows.append(per_area("%s, grid search (A*), %d" % (size, n), lambda a: get(p[a], "paths", "%s_astar_%d_ms" % (size, n))))
        for n in (1, 10, 100, 1000):
            rows.append(per_area("%s, colonist walk path, %d" % (size, n), lambda a: get(p[a], "paths", "%s_walk_%d_ms" % (size, n))))
        rows.append([("%s walk paths that still cross an obstacle" % size)] + [get(p[a], "paths", "%s_walk_paths_through_obstacles" % size) or "-" for a in AREAS])
    out.append(table(head, rows))
    out.append("\nWhere a batch took over 30 s it was stopped and the time scaled up from the queries done.")
    q = {a: data("passes_a%d" % a) for a in AREAS}
    out.append("\n### A5. Whole-map passes (headless), ms for one call\n")
    keys = []
    for a in AREAS:
        for k in (get(q[a], "passes_ms") or {}):
            if k not in keys:
                keys.append(k)
    out.append(table(head, [per_area(k, lambda a, k=k: get(q[a], "passes_ms", k)) for k in keys]))
    out.append("\nThere is no whole-map lighting pass on the surface (day and night is one tint over the canvas); the mine's lighting works on its own fixed 48 x 32 map.")
    s = {a: data("save_a%d" % a) for a in AREAS}
    out.append("\n### A6. Saving (headless, 20 colonists). The game has no save file yet\n")
    rows = []
    for key, label in (("save_state_ms", "today's `save_state()`, ms"), ("json_ms", "to JSON, ms"), ("json_kb", "JSON size, KB"), ("binary_kb", "binary size, KB"), ("write_ms", "write file, ms"),
                       ("read_parse_ms", "read and parse, ms"), ("load_state_ms", "`load_state()`, ms"), ("world_things", "*estimate, whole world*: things recorded"), ("world_snapshot_ms", "*estimate*: gather, ms"),
                       ("world_binary_ms", "*estimate*: to binary, ms"), ("world_binary_kb", "*estimate*: binary size, KB"), ("world_binary_zstd_kb", "*estimate*: compressed, KB"), ("world_json_kb", "*estimate*: JSON size, KB"),
                       ("world_json_ms", "*estimate*: to JSON, ms"), ("world_parse_binary_ms", "*estimate*: parse binary, ms")):
        rows.append(per_area(label, lambda a, key=key: get(s[a], "save", key)))
    out.append(table(head, rows))
    out.append("\n### A7. Job board: one `pick_for()` for one colonist, median ms (headless)\n")
    for n in JOBS:
        j = {a: data("jobs_a%d_n%d" % (a, n)) for a in AREAS}
        rows = []
        for kind in ("nothing to do", "lumberjack role", "hauler role", "builder role", "chop task", "build task"):
            rows.append(per_area(kind, lambda a, kind=kind: get(j[a], "job_board", "scans", kind, "median_ms")))
        rows.append(per_area("frame ms with the jobs standing (headless)", lambda a: get(j[a], "job_board", "frame_idle", "frame_ms")))
        rows.append(per_area("frame ms with them marked for a task", lambda a: get(j[a], "job_board", "frame_marked", "frame_ms")))
        out.append("\n**%d open jobs** (a third trees, a third table blueprints, a third plank piles and large stones)\n" % n)
        out.append(table(head, rows))
    part_a = "\n".join(out) + "\n"
    out = ["### Colonists (quiet window, mixed roles, one settlement)\n"]
    for area in (1, 16):
        c = {n: data("colonists_a%d_n%d" % (area, n)) for n in COLONISTS}
        chead = ["%dx map" % area] + ["%d col." % n for n in COLONISTS]

        def row(label, fn, digits=None):
            return [label] + [num(fn(n), digits) for n in COLONISTS]

        def timed(n, key):
            v = get(c[n], "colony", "working", "timed", key)
            return v[0] if v else 0.0 if c[n] else None

        def each(n, key):
            v = timed(n, key)
            return None if v is None else v / n

        rows = [
            row("frame ms, mean", lambda n: get(c[n], "colony", "working", "frame_ms", "mean")),
            row("frame ms, median", lambda n: get(c[n], "colony", "working", "frame_ms", "p50")),
            row("frame ms, 95th percentile", lambda n: get(c[n], "colony", "working", "frame_ms", "p95")),
            row("frame ms, worst", lambda n: get(c[n], "colony", "working", "frame_ms", "max")),
            row("frames per second", lambda n: get(c[n], "colony", "working", "fps"), 0),
            row("colonist update (all), ms per frame", lambda n: timed(n, "colonist._process")),
            row("colonist update **per colonist** per frame, ms", lambda n: each(n, "colonist._process")),
            row("of it: job search (`pick_for`), ms per frame", lambda n: timed(n, "job_board.pick_for")),
            row("of it: walk planning (`_path_to`), ms per frame", lambda n: timed(n, "colonist._path_to")),
            row("of it: obstacle collection inside that, ms per frame", lambda n: timed(n, "footprints.base_rects")),
            row("of it: order AI other than the two above", lambda n: max(0.0, (timed(n, "colonist_order_ai.tick") or 0) - (timed(n, "job_board.pick_for") or 0) - (timed(n, "colonist._path_to") or 0)) if c[n] else None),
            row("of it: colonist code outside the order AI", lambda n: max(0.0, (timed(n, "colonist._process") or 0) - (timed(n, "colonist_order_ai.tick") or 0)) if c[n] else None),
            row("animation (`character_animator.pose`), ms per frame", lambda n: timed(n, "character_animator.pose")),
            row("UI: marks, bars, overlays, hover, prompts, ms per frame", lambda n: None if c[n] is None else sum(timed(n, k) or 0 for k in ("designation_mode._process", "character_bars._process", "work_overlay._process", "work_overlay._draw", "work_progress._process", "hover_names._process", "interaction._process", "colony._process", "speech_bubbles._process"))),
            row("debug-build guards, ms per frame", lambda n: None if c[n] is None else (timed(n, "held_item_guard._process") or 0) + (timed(n, "colonist_view_guard._process") or 0)),
            row("water layer (map size, not colonists), ms per frame", lambda n: timed(n, "water_layer._process")),
            row("render CPU ms (includes y-sort)", lambda n: get(c[n], "colony", "working", "render_cpu_ms")),
            row("render CPU ms with y-sort off", lambda n: get(c[n], "colony", "y_sort_off", "render_cpu_ms")),
            row("render GPU ms", lambda n: get(c[n], "colony", "working", "render_gpu_ms")),
            row("frames per second, debug guards off", lambda n: get(c[n], "colony", "debug_guards_off", "fps"), 0),
        ]
        out.append("\n**%dx map**\n" % area)
        out.append(table(chead, rows))
        notes = []
        for n in COLONISTS:
            states = get(c[n], "colony", "states_after_warmup")
            if states:
                notes.append("%d: %s; jobs %s" % (n, ", ".join("%s %d" % kv for kv in sorted(states.items())), ", ".join("%s %d" % kv for kv in sorted(get(c[n], "colony", "jobs_after_warmup").items(), key=lambda kv: -kv[1])[:6])))
        out.append("\nWhat they were doing after the warm-up: " + " | ".join(notes))
    out.append("\n### Runs with errors or without a result\n")
    out.append("\n".join(failures()) or "None.")
    return part_a, "\n".join(out) + "\n"


if __name__ == "__main__":
    parts = build()
    if "--into" in sys.argv:
        path = os.path.join(HERE, "REPORT.md")
        with open(path, encoding="utf-8") as f:
            report = f.read()
        for mark, text in zip("AB", parts):
            a, b = "<!-- TABLES %s START -->" % mark, "<!-- TABLES %s END -->" % mark
            head, rest = report.split(a, 1)
            tail = rest.split(b, 1)[1]
            report = head + a + "\n" + text + b + tail
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(report)
        print("REPORT.md tables rewritten")
    else:
        sys.stdout.reconfigure(errors="replace")
        print("".join(parts))
