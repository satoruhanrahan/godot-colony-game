#!/usr/bin/env python3
"""Stage 2, before and after, interleaved so that whatever else the machine is doing falls on both alike.

    python tools/scale_test/stage2_run.py [rounds] [before-commit]      3 rounds of the colonist runs, 2 of the path runs

before = the commit before stage 2 (git archive) with today's measure.gd; after = the working tree. Frozen copies, quiet and headless runs, one at a time.
Results: results/stage2/<before|after>_<task>_a<area>[_n<n>]_r<round>.json; then stage2_summary.py --into.
"""
import importlib.util
import io
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
P = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import make_copy  # noqa: E402
import run_all  # noqa: E402

BEFORE = sys.argv[2] if len(sys.argv) > 2 else "f8478eb"

OUT = os.path.join(HERE, "results", "stage2")
os.makedirs(OUT, exist_ok=True)
ROOT = os.path.join(tempfile.gettempdir(), "colony_scale")
SOURCE = os.path.join(ROOT, "s2source")
shutil.rmtree(SOURCE, ignore_errors=True)
os.makedirs(SOURCE)
data = subprocess.run(["git", "archive", "--format=tar", BEFORE], cwd=P, capture_output=True, check=True).stdout
with tarfile.open(fileobj=io.BytesIO(data)) as t:
    t.extractall(SOURCE)
shutil.copytree(os.path.join(P, ".godot"), os.path.join(SOURCE, ".godot"), ignore=shutil.ignore_patterns("editor"), copy_function=shutil.copyfile)
shutil.copyfile(os.path.join(P, "tools", "scale_test", "measure.gd"), os.path.join(SOURCE, "tools", "scale_test", "measure.gd"))
# the committed make_copy.py (its timed functions exist in that code)

spec = importlib.util.spec_from_file_location("make_copy_before", os.path.join(SOURCE, "tools", "scale_test", "make_copy.py"))
before_copy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(before_copy)

copies = {}
for label, maker, areas in (("before", before_copy, (1, 4, 16)), ("after", make_copy, (1, 4, 16))):
    maker.ROOT = os.path.join(ROOT, "s2" + label)
    for a in areas:
        copies[(label, a)] = maker.make(a, lambda *_: None)["path"]
    # (a fresh copy imports its scripts' names once before anything is measured)
    for a in areas:
        subprocess.run([sys.executable, os.path.join(copies[(label, a)], "tools", "run_game.py"), "import"], capture_output=True)
print("copies made", flush=True)

run_all.RESULTS = OUT
rounds = int(sys.argv[1]) if len(sys.argv) > 1 else 3
runs = [("colonists", 1, n) for n in (5, 20, 50, 100, 200)]
for r in range(1, rounds + 1):
    todo = runs + ([("path", a, 0) for a in (1, 4, 16)] if r <= 2 else [])
    for task, area, n in todo:
        order = ("before", "after") if r % 2 == 1 else ("after", "before")
        for label in order:
            run_all.run_one(copies[(label, area)], task, area, n, os.path.join(ROOT, "s2out", label), 900)
            name = run_all.name_of(task, area, n)
            shutil.move(os.path.join(OUT, name + ".json"), os.path.join(OUT, "%s_%s_r%d.json" % (label, name, r)))
            print("  ^ %s" % label, flush=True)
for (label, a), path in copies.items():
    (before_copy if label == "before" else make_copy).remove(path)
shutil.rmtree(SOURCE, ignore_errors=True)
print("done")
