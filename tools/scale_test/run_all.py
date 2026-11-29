#!/usr/bin/env python3
"""Runs the scale measurements and writes one JSON per measurement into tools/scale_test/results/.

    python tools/scale_test/run_all.py                       everything not measured yet
    python tools/scale_test/run_all.py --only gen,render --areas 1,16
    python tools/scale_test/run_all.py --force               measure again

Each measurement is its own Godot process in a copy of the project (make_copy.py), started by that copy's tools/run_game.py: BB_HEADLESS=1, except what draws (render, colonists),
which runs with BB_QUIET=1, one at a time. Nothing appears on the screen or makes a sound.
"""
import argparse
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import make_copy  # noqa: E402

RESULTS = os.path.join(HERE, "results")
AREAS = [1, 2, 4, 8, 16]
JOB_COUNTS = [0, 100, 1000, 5000]
COLONISTS = [5, 20, 50, 100, 200]
RENDERS = {"render", "colonists"}


def plan(areas, only, colony_areas):
    runs = []
    for a in areas:
        for task in ("gen", "passes", "path", "save", "savegame", "render"):
            runs.append((task, a, 0))
        for n in JOB_COUNTS:
            runs.append(("jobs", a, n))
    for a in colony_areas:
        for n in COLONISTS:
            runs.append(("colonists", a, n))
    return [r for r in runs if not only or r[0] in only]


def name_of(task, area, n):
    return "%s_a%d%s" % (task, area, "_n%d" % n if task in ("jobs", "colonists") else "")


def run_one(copy, task, area, n, out_root, timeout):
    name = name_of(task, area, n)
    out = os.path.join(out_root, name)
    os.makedirs(out, exist_ok=True)
    env = dict(os.environ, SCALE_TASK=task, SCALE_AREA=str(area), SCALE_N=str(n), SCALE_OUT=out.replace("\\", "/"), BB_NO_FEAR="1")
    env.pop("BB_QUIET", None)
    env.pop("BB_HEADLESS", None)
    cmd = [sys.executable, os.path.join(copy, "tools", "run_game.py"), "scene", "res://tools/scale_test/measure.tscn", "--out", out, "--timeout", str(timeout)]
    if task in RENDERS:
        cmd.append("--render")
    t0 = time.time()
    done = subprocess.run(cmd, env=env, capture_output=True, text=True, errors="replace")
    took = time.time() - t0
    try:
        with open(os.path.join(out, "scene.out"), encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError:
        text = ""
    data = None
    for line in text.splitlines():
        if line.startswith("RESULT "):
            data = json.loads(line[7:])
    errors = [l.strip() for l in text.splitlines() if "SCRIPT ERROR" in l or "Parse Error" in l]
    mode = "quiet" if task in RENDERS else "headless"
    record = {"name": name, "task": task, "area": area, "n": n, "mode": mode, "seconds": round(took, 1), "ok": data is not None, "script_errors": len(errors),
              "first_errors": sorted(set(errors))[:5], "timed_out": "timed out" in done.stdout, "launcher": [l for l in done.stdout.splitlines() if l.startswith(("exit", "processes", "  "))], "data": data}
    if data is None:
        record["tail"] = text.splitlines()[-25:]
    with open(os.path.join(RESULTS, name + ".json"), "w", encoding="utf-8") as f:
        json.dump(record, f, indent=1)
    print("%-22s %-8s %6.0f s  %s%s" % (name, mode, took, "ok" if data is not None else "FAILED", "  (%d script errors)" % len(errors) if errors else ""), flush=True)
    return record


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--areas", default=",".join(map(str, AREAS)))
    parser.add_argument("--colony-areas", default="1,16")
    parser.add_argument("--only", default="")
    parser.add_argument("--force", action="store_true")
    parser.add_argument("--keep", action="store_true", help="keep the project copies in the temp folder")
    parser.add_argument("--timeout", type=int, default=900)
    args = parser.parse_args()
    os.makedirs(RESULTS, exist_ok=True)
    open(os.path.join(RESULTS, ".gdignore"), "a").close()
    areas = [int(a) for a in args.areas.split(",") if a]
    colony_areas = [int(a) for a in args.colony_areas.split(",") if a]
    only = set(filter(None, args.only.split(",")))
    runs = [r for r in plan(areas, only, colony_areas) if args.force or not os.path.isfile(os.path.join(RESULTS, name_of(*r) + ".json"))]
    out_root = os.path.join(make_copy.ROOT, "out")
    copies = {}
    for task, area, n in runs:
        if area not in copies:
            info = make_copy.make(area)
            copies[area] = info["path"]
            with open(os.path.join(RESULTS, "copy_a%d.json" % area), "w", encoding="utf-8") as f:
                json.dump(info, f, indent=1)
        run_one(copies[area], task, area, n, out_root, args.timeout)
    if not args.keep:
        for path in copies.values():
            make_copy.remove(path)
    print("done: %d measurement(s)" % len(runs))


if __name__ == "__main__":
    main()
