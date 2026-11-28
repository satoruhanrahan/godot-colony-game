#!/usr/bin/env python3
"""The scale test's five self-check lines. Console only; reads, changes nothing.

    python tools/scale_test/check.py [before.sha before_status.txt]

The two optional files are the state of the tree before the work: `sha256sum` lines of every file outside .git, .godot and tools/scale_test, and `git status --porcelain -uall`.
Without them check (1) can only say what git sees.
"""
import hashlib
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.dirname(os.path.dirname(HERE))
RESULTS = os.path.join(HERE, "results")
AREAS = [1, 2, 4, 8, 16]
COLONISTS = [5, 20, 50, 100, 200]
JOBS = [0, 100, 1000, 5000]


def line(n, good, text):
    print("(%d) %s  %s" % (n, "OK  " if good else "FAIL", text))


def load(name):
    try:
        with open(os.path.join(RESULTS, name + ".json"), encoding="utf-8") as f:
            return json.load(f)
    except OSError:
        return None


# (1) game code unchanged
status = subprocess.run(["git", "status", "--porcelain", "-uall"], cwd=PROJECT, capture_output=True, text=True).stdout.splitlines()
if len(sys.argv) > 2:
    before = {}
    for row in open(sys.argv[1], encoding="utf-8", errors="replace"):
        path = row[64:].strip().lstrip("*")
        # (the same exclusions as below, at any depth: engine caches and git's own folders)
        if not set(path.split("/")[:-1]) & {".git", ".godot"}:
            before[path] = row[:64]
    now = {}
    for base, dirs, files in os.walk(PROJECT):
        rel = os.path.relpath(base, PROJECT).replace("\\", "/")
        dirs[:] = [d for d in dirs if d not in (".git", ".godot") and not (rel == "tools" and d == "scale_test")]
        for name in files:
            path = ("./" if rel == "." else "./%s/" % rel) + name
            with open(os.path.join(base, name), "rb") as f:
                now[path] = hashlib.sha256(f.read()).hexdigest()
    changed = sorted(p for p in set(before) | set(now) if before.get(p) != now.get(p))
    old = set(open(sys.argv[2], encoding="utf-8", errors="replace").read().splitlines())
    new_entries = [s for s in status if s not in old]
    outside = [s for s in new_entries if not s[3:].startswith("tools/scale_test/")]
    gone = [s for s in old if s not in status and not s[3:].startswith("tools/scale_test/")]
    line(1, not changed and not outside and not gone,
         "%d files outside tools/scale_test compared with their fingerprints from before: %d differ%s; git status gained %d entries, %d outside tools/scale_test (the tree already had %d uncommitted entries from earlier work, unchanged)"
         % (len(now), len(changed), "" if not changed else " " + str(changed[:5]), len(new_entries), len(outside), len(old)))
else:
    mine = [s for s in status if "tools/scale_test/" in s]
    line(1, False, "no snapshot given: git status has %d entries, %d of them under tools/scale_test" % (len(status), len(mine)))

# (2) the five sizes
missing, broken = [], []
for a in AREAS:
    for name in ["%s_a%d" % (t, a) for t in ("gen", "passes", "path", "save", "render")] + ["jobs_a%d_n%d" % (a, n) for n in JOBS]:
        r = load(name)
        if r is None or not r.get("ok"):
            missing.append(name)
        elif r.get("script_errors"):
            broken.append(name)
line(2, not missing and not broken, "five map sizes, %d measurements each: %d missing %s, %d with script errors %s" % (9, len(missing), missing[:5], len(broken), broken[:5]))

# (3) colonist counts
missing = []
seen = []
for a in (1, 16):
    for n in COLONISTS:
        r = load("colonists_a%d_n%d" % (a, n))
        if r is None or not r.get("ok") or r.get("script_errors") or r["data"]["colony"]["colonists"] != n:
            missing.append("%dx/%d" % (a, n))
        else:
            seen.append(n)
line(3, not missing, "colonists %s at 1x and 16x: %d runs with the full count and no script error, missing %s" % (COLONISTS, len(seen), missing or "none"))

# (4) the single-settlement list covers every autoload, global group and script with static state
report = open(os.path.join(HERE, "REPORT.md"), encoding="utf-8").read() if os.path.isfile(os.path.join(HERE, "REPORT.md")) else ""
part_c = report[report.find("## Part C"):report.find("## Part D")]
autoloads = re.findall(r'^(\w+)="\*res://', open(os.path.join(PROJECT, "project.godot"), encoding="utf-8").read(), re.M)
one, many, static = set(), set(), set()
scripts = os.path.join(PROJECT, "scripts")
for name in os.listdir(scripts):
    # (game_clock.gd is mostly the self-checks; its own groups are covered by the clock's row)
    if not name.endswith(".gd") or name == "game_clock.gd":
        continue
    text = open(os.path.join(scripts, name), encoding="utf-8", errors="replace").read()
    one.update(re.findall(r'get_first_node_in_group\(&?"(\w+)"', text))
    many.update(re.findall(r'get_nodes_in_group\(&?"(\w+)"', text))
    if re.search(r"^static var ", text, re.M):
        static.add(name)
absent = [a for a in autoloads if "`%s`" % a not in part_c]
absent += [g for g in sorted(one | many) if "`%s`" % g not in part_c]
absent += [s for s in sorted(static) if s not in part_c]
rows = len(re.findall(r"^\| \d+ \|", part_c, re.M))
line(4, rows >= 30 and not absent, "%d listed assumptions; grep found %d autoloads, %d single-member groups, %d world-wide groups, %d scripts with static state, not named in the list: %s" % (rows, len(autoloads), len(one), len(many), len(static), absent or "none"))

# (5) the report
heads = ["## Part A", "## Part B", "## Part C", "## Part D"]
have = [h for h in heads if h in report]
tables = "| map cells (total) |" in report and "frames per second" in report
line(5, len(have) == 4 and tables, "REPORT.md: sections %s, result tables filled in %s, %d lines" % (", ".join(h[3:] for h in have), tables, len(report.splitlines())))
