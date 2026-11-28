#!/usr/bin/env python3
"""The tables of the stage 1 section of REPORT.md, from results/stage1 (stage_run.py) and the audit's job board results.

    python tools/scale_test/stage_summary.py          prints them
    python tools/scale_test/stage_summary.py --into   rewrites what is between <!-- STAGE1 TABLES START --> and END in REPORT.md
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
STAGE = os.path.join(HERE, "results", "stage1")
AREAS = [1, 4, 16]


def load(path):
    with open(path, encoding="utf-8") as f:
        r = json.load(f)
    assert r["ok"] and not r["script_errors"], path
    return r["data"]


def runs(label, task, area, n=0):
    out = []
    for r in (1, 2):
        name = "%s_%s_a%d%s_r%d.json" % (label, task, area, "_n%d" % n if n else "", r)
        if os.path.isfile(os.path.join(STAGE, name)):
            out.append(load(os.path.join(STAGE, name)))
    assert out, (label, task, area, n)
    return out


def mean(values):
    values = list(values)
    return sum(values) / len(values)


def num(v):
    if v >= 100:
        return "%.0f" % v
    if v >= 10:
        return "%.1f" % v
    if v >= 0.1:
        return "%.2f" % v
    return "%.3f" % v


def table(head, rows):
    out = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    out += ["| " + " | ".join(str(c) for c in row) + " |" for row in rows]
    return "\n".join(out)


def render():
    rows = []
    phases = [("standing still", "still"), ("camera moving", "moving")]
    for title, key in phases:
        for stat, label in (("mean", "frame ms, mean"), ("p95", "frame ms, 95th percentile")):
            row = ["%s: %s" % (title, label)]
            for a in AREAS:
                for when in ("before", "after"):
                    row.append(num(mean(d["render"][key]["frame_ms"][stat] for d in runs(when, "render", a))))
            rows.append(row)
    timed = [("water sounds (`_ambient` + `_ocean_ambient`)", ["water_layer._ambient", "water_layer._ocean_ambient"]), ("water drawing (`_draw`)", ["water_layer._draw"]),
             ("prompts (`interaction._process`)", ["interaction._process"]), ("hover names", ["hover_names._process"]), ("tree bases (`tree_blocker._process`)", ["tree_blocker._process"])]
    for label, keys in timed:
        row = ["standing still, ms a frame: " + label]
        for a in AREAS:
            for when in ("before", "after"):
                values = [sum(d["render"]["still"]["timed"].get(k, [0, 0])[0] for k in keys) for d in runs(when, "render", a)]
                row.append("none" if max(values) == 0 else num(mean(values)))
        rows.append(row)
    head = ["", "1x before", "1x after", "4x before", "4x after", "16x before", "16x after"]
    return table(head, rows)


def colonists():
    rows = []
    for label, get in (("frame ms, mean", lambda w: w["frame_ms"]["mean"]), ("frame ms, median", lambda w: w["frame_ms"]["p50"]), ("frame ms, 95th percentile", lambda w: w["frame_ms"]["p95"]),
                       ("frame ms, worst (each run)", None), ("frames per second", lambda w: w["fps"])):
        row = [label]
        for n in (20, 50):
            for when in ("before", "after"):
                data = [d["colony"]["working"] for d in runs(when, "colonists", 1, n)]
                row.append(", ".join(num(w["frame_ms"]["max"]) for w in data) if get is None else num(mean(get(w) for w in data)))
        rows.append(row)
    return table(["1x map", "20 colonists before", "20 colonists after", "50 colonists before", "50 colonists after"], rows)


def lookups():
    data = {a: load(os.path.join(STAGE, "after_lookups_a%d_r1.json" % a))["lookups"] for a in AREAS}
    rows = []
    for name in data[1]["calls"]:
        row = [name]
        for a in AREAS:
            c = data[a]["calls"][name]
            row += [num(c["old_ms"]), num(c["new_ms"])]
        rows.append(row)
    still = ["cells and objects looked at per frame, standing still (most / mean of 600 frames)"]
    for a in AREAS:
        s = data[a]["standing_still_600_frames"]
        still += ["-", "%d / %.0f" % (s["most_per_frame"], s["mean_per_frame"])]
    rows.append(still)
    return table(["ms per call (median)", "1x old", "1x new", "4x old", "4x new", "16x old", "16x new"], rows)


def jobs():
    cases = [(1, 1000), (16, 1000), (1, 5000)]
    before = {c: load(os.path.join(HERE, "results", "jobs_a%d_n%d.json" % c))["job_board"] for c in cases}
    after = {c: load(os.path.join(STAGE, "after_jobs_a%d_n%d_r1.json" % c))["job_board"] for c in cases}
    rows = []
    for kind in ("hauler role", "builder role", "build task", "chop task", "lumberjack role"):
        row = ["one pick: " + kind + ", ms"]
        for c in cases:
            row += [num(before[c]["scans"][kind]["median_ms"]), num(after[c]["scans"][kind]["median_ms"])]
        rows.append(row)
    for key, label in (("frame_idle", "frame ms, jobs standing (headless)"), ("frame_marked", "frame ms, jobs marked (headless)")):
        row = [label]
        for c in cases:
            row += [num(before[c][key]["frame_ms"]), num(after[c][key]["frame_ms"])]
        rows.append(row)
    return table(["", "1x, 1000 jobs before", "after", "16x, 1000 jobs before", "after", "1x, 5000 jobs before", "after"], rows)


def main():
    text = "\n\n".join([
        "### Drawing and standing still (quiet mode, two runs each, means)", render(),
        "### 20 and 50 colonists on the 1x map (quiet mode, two runs each)", colonists(),
        "### Each lookup, old and new (headless; the old one is the same build with the debug switch `SpatialIndex.full_scan`)", lookups(),
        "### The job board with many jobs (headless; before = the audit's runs, Part A)", jobs()])
    if "--into" in sys.argv:
        path = os.path.join(HERE, "REPORT.md")
        with open(path, "rb") as f:
            report = f.read().decode("utf-8")
        crlf = "\r\n" in report
        report = report.replace("\r\n", "\n")
        start, end = "<!-- STAGE1 TABLES START -->", "<!-- STAGE1 TABLES END -->"
        i, j = report.index(start) + len(start), report.index(end)
        report = report[:i] + "\n" + text + "\n" + report[j:]
        with open(path, "wb") as f:
            f.write((report.replace("\n", "\r\n") if crlf else report).encode("utf-8"))
        print("REPORT.md updated")
    else:
        print(text)


if __name__ == "__main__":
    main()
