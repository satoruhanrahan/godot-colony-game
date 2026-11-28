#!/usr/bin/env python3
"""The before / after measurements of a performance stage: the same runs, on frozen copies of the code, two repeats each.

    python tools/scale_test/stage_run.py before        # on the code as it is now
    python tools/scale_test/stage_run.py after
    python tools/scale_test/stage_run.py after --only lookups

Results go to results/stage1/<label>_<task>_a<area>[_n<n>]_r<repeat>.json. Runs one at a time, quiet (see run_all.py).
The copies are all made first, so files edited while it runs do not change what is measured.
"""
import argparse
import os
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import make_copy  # noqa: E402
import run_all  # noqa: E402

OUT = os.path.join(HERE, "results", "stage1")
RUNS = [("render", 1, 0), ("render", 4, 0), ("render", 16, 0), ("colonists", 1, 20), ("colonists", 1, 50)]
# (lookups compares old and new in one process; the job board's "before" is the scale test's own jobs results)
AFTER_ONLY = [("lookups", 1, 0), ("lookups", 4, 0), ("lookups", 16, 0), ("jobs", 1, 1000), ("jobs", 16, 1000), ("jobs", 1, 5000)]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("label", choices=["before", "after"])
    parser.add_argument("--only", default="")
    parser.add_argument("--repeats", type=int, default=2)
    args = parser.parse_args()
    os.makedirs(OUT, exist_ok=True)
    runs = RUNS + (AFTER_ONLY if args.label == "after" else [])
    if args.only:
        runs = [r for r in runs if r[0] in args.only.split(",")]
    copies = {}
    root = make_copy.ROOT
    make_copy.ROOT = os.path.join(root, args.label)
    for area in sorted({r[1] for r in runs}):
        copies[area] = make_copy.make(area)["path"]
    print("copies made", flush=True)
    results = run_all.RESULTS
    for repeat in range(1, args.repeats + 1):
        for task, area, n in runs:
            if task in ("lookups", "jobs") and repeat > 1:
                continue
            run_all.RESULTS = OUT
            record = run_all.run_one(copies[area], task, area, n, os.path.join(make_copy.ROOT, "out"), 900)
            name = run_all.name_of(task, area, n)
            shutil.move(os.path.join(OUT, name + ".json"), os.path.join(OUT, "%s_%s_r%d.json" % (args.label, name, repeat)))
            run_all.RESULTS = results
    for path in copies.values():
        make_copy.remove(path)
    print("done %s" % args.label)


if __name__ == "__main__":
    main()
