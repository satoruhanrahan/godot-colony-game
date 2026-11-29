#!/usr/bin/env python3
"""The tables of the stage 2 section of REPORT.md, from results/stage2 (stage2_run.py: before and after runs, interleaved; medians of the rounds).

    python tools/scale_test/stage2_summary.py          prints them
    python tools/scale_test/stage2_summary.py --into   rewrites what is between <!-- STAGE2 TABLES START --> and END in REPORT.md
"""
import glob
import json
import os
import statistics
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
STAGE = os.path.join(HERE, "results", "stage2")
NS = [5, 20, 50, 100, 200]
AREAS = [1, 4, 16]


def runs(label, task, area, n=0):
    pattern = "%s_%s_a%d%s_r*.json" % (label, task, area, "_n%d" % n if task == "colonists" else "")
    out = []
    for path in sorted(glob.glob(os.path.join(STAGE, pattern))):
        with open(path, encoding="utf-8") as f:
            r = json.load(f)
        assert r["ok"] and not r["script_errors"], path
        out.append(r["data"])
    assert out, pattern
    return out


def num(v):
    if v >= 100:
        return "%.0f" % v
    if v >= 10:
        return "%.1f" % v
    if v >= 0.1:
        return "%.2f" % v
    if v >= 0.001:
        return "%.3f" % v
    return "%.4f" % v


def table(head, rows):
    out = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    out += ["| " + " | ".join(str(c) for c in row) + " |" for row in rows]
    return "\n".join(out)


def timed(w, key):
    return w["timed"].get(key, [0, 0])[0]


def colonists():
    def med(label, n, get):
        return statistics.median(get(d["colony"]["working"], n) for d in runs(label, "colonists", 1, n))

    # (before: colonist._path_to; after: every ask for a way and every step's check of it, which include the planning they do)
    walk = lambda w, n: timed(w, "walk_route.ask") + timed(w, "walk_route.keep") if "walk_route.keep" in w["timed"] else timed(w, "colonist._path_to")
    metrics = [
        ("frame ms, mean", lambda w, n: w["frame_ms"]["mean"]),
        ("frame ms, median", lambda w, n: w["frame_ms"]["p50"]),
        ("frame ms, 95th percentile", lambda w, n: w["frame_ms"]["p95"]),
        ("frames per second", lambda w, n: w["fps"]),
        ("colonist update, ms a frame", lambda w, n: timed(w, "colonist._process")),
        ("cost per colonist, ms a frame", lambda w, n: timed(w, "colonist._process") / n),
        ("walk planning, ms a frame (before `_path_to`; after `WalkRoute.ask` + `keep`)", walk),
        ("walk plans a frame", lambda w, n: w["timed"].get("nav_grid.route", w["timed"].get("footprints.path_around", [0, 0]))[1]),
    ]
    rows = []
    for title, get in metrics:
        row = [title]
        for n in NS:
            row += [num(med(label, n, get)) for label in ("before", "after")]
        rows.append(row)
    head = ["1x map"]
    for n in NS:
        head += ["%d colonists before" % n, "after"]
    spread = []
    for n in NS:
        for label in ("before", "after"):
            values = [d["colony"]["working"]["frame_ms"]["mean"] for d in runs(label, "colonists", 1, n)]
            spread.append("%d %s: %s" % (n, label, ", ".join(num(v) for v in values)))
    return table(head, rows) + "\n\nFrame ms (mean) of each round: " + "; ".join(spread) + "."


def sixty():
    lines = []
    for label in ("before", "after"):
        points = [(n, statistics.median(d["colony"]["working"]["frame_ms"]["mean"] for d in runs(label, "colonists", 1, n))) for n in NS]
        limit = 1000.0 / 60.0
        where = "below %d" % NS[0]
        for (a, fa), (b, fb) in zip(points, points[1:]):
            if fa <= limit:
                where = "about %d" % round(a + (limit - fa) / (fb - fa) * (b - a)) if fb > limit else "beyond %d" % b
        if points[-1][1] <= limit:
            where = "beyond %d" % NS[-1]
        lines.append("%s: **%s colonists** (50 colonists: %.1f ms a frame)" % (label, where, dict(points)[50]))
    return "Where 60 fps ends on the 1x map (interpolated between the counts measured, mean frame time): " + "; ".join(lines) + "."


def paths():
    rows = []
    data = {(label, a): runs(label, "path", a) for label in ("before", "after") for a in AREAS}

    def med(label, a, key):
        values = [d["paths"][key] for d in data[(label, a)] if key in d["paths"]]
        return statistics.median(values) if values else None

    for kind in ("short", "long"):
        row = ["1,000 %s walk queries, ms" % kind]
        for a in AREAS:
            row += [num(med("before", a, "%s_walk_1000_ms" % kind)), num(med("after", a, "%s_nav_1000_ms" % kind))]
        rows.append(row)
    head = ["", "1x before", "after", "4x before", "after", "16x before", "after"]
    first = table(head, rows)
    keys = [("solid things listed", "grid_solids"), ("grid build from nothing, ms", "grid_build_ms"), ("grid memory, KB", "grid_memory_kb"), ("one incremental update, ms", "update_ms"),
            ("one A* backup query (short), ms", "fine_route_short_ms"), ("mine grid build, ms (%d cells)" % med("after", 1, "mine_cells"), "mine_grid_build_ms"), ("one mine cell update, ms", "mine_update_ms")]
    rows = [[title] + [num(med("after", a, key)) for a in AREAS] for title, key in keys]
    return first + "\n\n" + table(["navigation grid", "1x", "4x", "16x"], rows)


def main():
    text = "\n\n".join(["### Colonists on the 1x map (quiet mode, debug build; medians of the rounds)", colonists(), sixty(), "### Path queries and the grid (headless)", paths()])
    if "--into" in sys.argv:
        path = os.path.join(HERE, "REPORT.md")
        with open(path, "rb") as f:
            report = f.read().decode("utf-8")
        crlf = "\r\n" in report
        report = report.replace("\r\n", "\n")
        start, end = "<!-- STAGE2 TABLES START -->", "<!-- STAGE2 TABLES END -->"
        i, j = report.index(start) + len(start), report.index(end)
        report = report[:i] + "\n" + text + "\n" + report[j:]
        with open(path, "wb") as f:
            f.write((report.replace("\n", "\r\n") if crlf else report).encode("utf-8"))
        print("REPORT.md updated")
    else:
        print(text)


if __name__ == "__main__":
    main()
