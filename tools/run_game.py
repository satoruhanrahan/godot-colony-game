#!/usr/bin/env python3
"""Run the game without a window or a sound on your screen (Windows).

    python tools/run_game.py check 2-35 37-54      self-check worlds, 8 at a time
    python tools/run_game.py bugbash               the whole bug-bash, 8 processes at a time
    python tools/run_game.py bugbash --scenarios 9 --state fresh [--landed]
    python tools/run_game.py scene res://path.tscn [--render]
    python tools/run_game.py import                re-import the project (headless editor)
    python tools/run_game.py ps                    Godot processes that are running

Two modes (see scripts/run_mode.gd):
    BB_HEADLESS=1  --headless: no window, the Dummy audio driver. The default.
    BB_QUIET=1     a run that draws. Used by itself for whatever needs rendering; set BB_QUIET=1 to force it for any run.
There is no normal mode here. Every process is started on a Windows desktop that is never shown, so it cannot appear, take the focus, or get the mouse or keyboard,
and in a job object that ends it (and its children) if this script ends. Output and logs go to a temporary folder (--out), never to the game's own user:// logs.
Set GODOT to the executable if it is not at the default place.
"""
import argparse
import concurrent.futures
import ctypes
import json
import msvcrt
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
from ctypes import wintypes

PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GODOT = os.environ.get("GODOT", r"C:\Users\Sator\Downloads\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64.exe")
DESKTOP = "colony_quiet_runs"
JOBS = 8

# Self-check worlds that read pixels or lay out panels in a real window; every other one only reads logic and the console.
WORLDS_NEEDING_RENDERING = {53, 54}
# Bug-bash scenarios that need rendering (none: they check logic and print).
SCENARIOS_NEEDING_RENDERING = set()
ALL_WORLDS = [n for n in range(2, 58) if n != 36]
CHAIN_WORLDS = {2, 3, 4, 6, 21}
LANDED_WORLDS = {45, 46, 47, 49, 50, 51, 52, 53, 54}
BUGBASH_GROUPS = (
    [("fixed", state, sc) for state in ("fresh", "big") for sc in ("1", "2,3,4,5,6,7", "8,9", "10,11", "12", "13")]
    + [("landed", "fresh", sc) for sc in ("1,2,3,4,5,6,7", "8,9,10,11", "12", "13")]
)

# --- Windows -------------------------------------------------------------------------------------------------

user32 = ctypes.WinDLL("user32", use_last_error=True)
k32 = ctypes.WinDLL("kernel32", use_last_error=True)


class STARTUPINFOW(ctypes.Structure):
    _fields_ = [("cb", wintypes.DWORD), ("lpReserved", wintypes.LPWSTR), ("lpDesktop", wintypes.LPWSTR), ("lpTitle", wintypes.LPWSTR),
                ("dwX", wintypes.DWORD), ("dwY", wintypes.DWORD), ("dwXSize", wintypes.DWORD), ("dwYSize", wintypes.DWORD),
                ("dwXCountChars", wintypes.DWORD), ("dwYCountChars", wintypes.DWORD), ("dwFillAttribute", wintypes.DWORD), ("dwFlags", wintypes.DWORD),
                ("wShowWindow", wintypes.WORD), ("cbReserved2", wintypes.WORD), ("lpReserved2", ctypes.c_void_p),
                ("hStdInput", wintypes.HANDLE), ("hStdOutput", wintypes.HANDLE), ("hStdError", wintypes.HANDLE)]


class PROCESS_INFORMATION(ctypes.Structure):
    _fields_ = [("hProcess", wintypes.HANDLE), ("hThread", wintypes.HANDLE), ("dwProcessId", wintypes.DWORD), ("dwThreadId", wintypes.DWORD)]


class IO_COUNTERS(ctypes.Structure):
    _fields_ = [(n, ctypes.c_ulonglong) for n in ("r", "w", "o", "rb", "wb", "ob")]


class BASIC_LIMITS(ctypes.Structure):
    _fields_ = [("PerProcessUserTimeLimit", ctypes.c_longlong), ("PerJobUserTimeLimit", ctypes.c_longlong), ("LimitFlags", wintypes.DWORD),
                ("MinimumWorkingSetSize", ctypes.c_size_t), ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", wintypes.DWORD),
                ("Affinity", ctypes.c_size_t), ("PriorityClass", wintypes.DWORD), ("SchedulingClass", wintypes.DWORD)]


class EXTENDED_LIMITS(ctypes.Structure):
    _fields_ = [("Basic", BASIC_LIMITS), ("Io", IO_COUNTERS), ("ProcessMemoryLimit", ctypes.c_size_t), ("JobMemoryLimit", ctypes.c_size_t),
                ("PeakProcessMemoryUsed", ctypes.c_size_t), ("PeakJobMemoryUsed", ctypes.c_size_t)]


user32.CreateDesktopW.restype = wintypes.HANDLE
user32.CreateDesktopW.argtypes = [wintypes.LPCWSTR, wintypes.LPCWSTR, ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p]
k32.CreateJobObjectW.restype = wintypes.HANDLE
k32.CreateJobObjectW.argtypes = [ctypes.c_void_p, wintypes.LPCWSTR]
k32.SetInformationJobObject.argtypes = [wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD]
k32.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
k32.CreateProcessW.argtypes = [wintypes.LPCWSTR, wintypes.LPWSTR, ctypes.c_void_p, ctypes.c_void_p, wintypes.BOOL, wintypes.DWORD, ctypes.c_void_p, wintypes.LPCWSTR,
                               ctypes.c_void_p, ctypes.c_void_p]
for name in ("ResumeThread", "CloseHandle"):
    getattr(k32, name).argtypes = [wintypes.HANDLE]
k32.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
k32.TerminateProcess.argtypes = [wintypes.HANDLE, wintypes.UINT]
k32.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.c_void_p]

_desktop = None
_job = None
_lock = threading.Lock()
_prepare_lock = threading.Lock()


def _prepare() -> None:
    """The hidden desktop and the job that takes the processes with it, made once."""
    with _prepare_lock:
        _make_desktop_and_job()


def _make_desktop_and_job() -> None:
    global _desktop, _job
    if _job:
        return
    # (no crash or "not responding" boxes: the children inherit this)
    k32.SetErrorMode(0x0001 | 0x0002 | 0x8000)
    _desktop = user32.CreateDesktopW(DESKTOP, None, None, 0, 0x10000000, None)
    if not _desktop:
        sys.exit("cannot create the hidden desktop (error %d): nothing was started" % ctypes.get_last_error())
    _job = k32.CreateJobObjectW(None, None)
    limits = EXTENDED_LIMITS()
    limits.Basic.LimitFlags = 0x2000  # KILL_ON_JOB_CLOSE
    if not _job or not k32.SetInformationJobObject(_job, 9, ctypes.byref(limits), ctypes.sizeof(limits)):
        sys.exit("cannot create the job object (error %d): nothing was started" % ctypes.get_last_error())


class Run:
    """One Godot process. mode: "headless" or "quiet"."""

    def __init__(self, label, args, mode, env, out_dir, timeout):
        self.label, self.args, self.mode, self.env, self.timeout = label, args, mode, env, timeout
        self.out = os.path.join(out_dir, label + ".out")
        self.log = os.path.join(out_dir, label + ".godot.log")
        self.pid = 0
        self.code = None
        self.timed_out = False
        self.seconds = 0.0

    def command(self):
        mode_args = ["--headless"] if self.mode == "headless" else ["--audio-driver", "Dummy"]
        return [GODOT, *mode_args, "--path", PROJECT, "--log-file", self.log, *self.args]

    def environment(self):
        env = dict(os.environ)
        env.pop("BB_HEADLESS", None)
        env.pop("BB_QUIET", None)
        for key, value in self.env.items():
            if value is None:
                env.pop(key, None)
            else:
                env[key] = value
        env["BB_HEADLESS" if self.mode == "headless" else "BB_QUIET"] = "1"
        return env

    def start(self):
        _prepare()
        env = self.environment()
        block = ctypes.create_unicode_buffer("".join("%s=%s\0" % (k, env[k]) for k in sorted(env, key=str.upper)) + "\0")
        cmd = ctypes.create_unicode_buffer(subprocess.list2cmdline(self.command()))
        si = STARTUPINFOW()
        si.cb = ctypes.sizeof(si)
        si.lpDesktop = "winsta0\\" + DESKTOP
        si.dwFlags = 0x100  # STARTF_USESTDHANDLES
        pi = PROCESS_INFORMATION()
        # one at a time: the output handle is inheritable only while its own process is being made
        with _lock, open(self.out, "wb") as out, open(os.devnull, "rb") as null:
            handles = [msvcrt.get_osfhandle(f.fileno()) for f in (null, out)]
            for h in handles:
                os.set_handle_inheritable(h, True)
            si.hStdInput, si.hStdOutput, si.hStdError = handles[0], handles[1], handles[1]
            # suspended, into the job, then let go: nothing it starts can escape
            ok = k32.CreateProcessW(None, cmd, None, None, True, 0x00000400 | 0x00000004, block, PROJECT, ctypes.byref(si), ctypes.byref(pi))
            error = ctypes.get_last_error()
            for h in handles:
                os.set_handle_inheritable(h, False)
        if not ok:
            raise OSError("could not start Godot (error %d): %s" % (error, GODOT))
        self.pid, self._process = pi.dwProcessId, pi.hProcess
        if not k32.AssignProcessToJobObject(_job, pi.hProcess):
            k32.TerminateProcess(pi.hProcess, 1)
            raise OSError("could not put process %d in the job (error %d)" % (self.pid, ctypes.get_last_error()))
        k32.ResumeThread(pi.hThread)
        k32.CloseHandle(pi.hThread)

    def poll(self):
        """True while it is running."""
        return k32.WaitForSingleObject(self._process, 0) == 0x102

    def wait(self):
        started = time.time()
        try:
            while self.poll():
                if time.time() - started > self.timeout:
                    self.timed_out = True
                    break
                k32.WaitForSingleObject(self._process, 200)
        finally:
            if self.poll():
                k32.TerminateProcess(self._process, 1)
                k32.WaitForSingleObject(self._process, 5000)
            code = wintypes.DWORD()
            k32.GetExitCodeProcess(self._process, ctypes.byref(code))
            k32.CloseHandle(self._process)
            self.code = code.value
            self.seconds = time.time() - started
        return self

    def text(self):
        try:
            with open(self.out, encoding="utf-8", errors="replace") as f:
                return f.read()
        except OSError:
            return ""


def execute(run):
    run.start()
    return run.wait()


def mode_for(needs_rendering):
    if needs_rendering or os.environ.get("BB_QUIET") == "1":
        return "quiet"
    return "headless"


def godot_processes():
    """[(pid, command line)] of every Godot process (the godot-ai server is not Godot)."""
    ps = ("Get-CimInstance Win32_Process -Filter \"Name like 'Godot%'\" | Where-Object { $_.Name -notlike 'godot-ai*' } | "
          "Select-Object ProcessId, CommandLine | ConvertTo-Json -Compress")
    out = subprocess.run(["powershell", "-NoProfile", "-NonInteractive", "-Command", ps], capture_output=True, text=True,
                         creationflags=0x08000000).stdout.strip()
    if not out:
        return []
    data = json.loads(out)
    return [(d["ProcessId"], d["CommandLine"] or "") for d in (data if isinstance(data, list) else [data])]


def report_processes(mine):
    left = godot_processes()
    editors = [p for p in left if "--editor" in p[1]]
    others = [p for p in left if "--editor" not in p[1]]
    stuck = [p for p in others if p[0] in mine]
    print("processes: %d started here, %d of them still running%s" % (len(mine), len(stuck), "" if not stuck else ": %s" % [p[0] for p in stuck]))
    for pid, line in others:
        if pid not in mine:
            print("  also running (not started by this run, left alone): %d  %s" % (pid, line[:200]))
    for pid, _ in editors:
        print("  your editor (left alone): %d" % pid)
    return not stuck


def run_all(runs, jobs):
    modes = {}
    for r in runs:
        modes[r.mode] = modes.get(r.mode, 0) + 1
    print("%d run(s); modes: %s (headless ones %d at a time, quiet ones one at a time)" % (len(runs), ", ".join("%s %d" % (m, n) for m, n in sorted(modes.items())), jobs))
    # drawing runs go one at a time: frame times and pixel checks are not to share the graphics card
    plain = [r for r in runs if r.mode == "headless"]
    drawing = [r for r in runs if r.mode == "quiet"]
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as pool:
        for r in pool.map(execute, plain):
            yield r
    for r in drawing:
        yield execute(r)


def parse_numbers(items):
    out = []
    for item in items:
        for part in item.split(","):
            if "-" in part:
                a, b = part.split("-")
                out.extend(n for n in range(int(a), int(b) + 1) if n in ALL_WORLDS)
            elif part:
                out.append(int(part))
    return out


def world_run(n, out_dir, timeout):
    env = {"SEQ": str(n), "CHAIN": "1" if n in CHAIN_WORLDS else "0", "LANDED": "1" if n in LANDED_WORLDS else "0",
           "BB_NO_FEAR": None if n == 51 else "1",
           # (the game autosaves: into this run's own folder, never the player's saves)
           "BB_SAVE_DIR": os.path.join(out_dir, "saves_w%d" % n).replace("\\", "/")}
    if n == 54:
        env.update({"SUBVP": "1", "FIRST_SEED": "63115"})
    return Run("w%d" % n, ["res://tools/selfcheck.tscn"], mode_for(n in WORLDS_NEEDING_RENDERING), env, out_dir, timeout)


def cmd_check(args):
    worlds = parse_numbers(args.worlds) or ALL_WORLDS
    runs = [world_run(n, args.out, args.timeout) for n in worlds]
    mine, bad = [], 0
    for r in run_all(runs, args.jobs):
        mine.append(r.pid)
        text = r.text()
        fails = [line for line in text.splitlines() if "SELF-CHECK" in line and line.rstrip().endswith("FAIL")]
        oks = len([line for line in text.splitlines() if "SELF-CHECK" in line and re.search(r"\sOK(\s*\(.*\))?$", line.rstrip())])
        errors = text.count("SCRIPT ERROR")
        done = "XTEST DONE" in text
        good = done and not fails and not errors and not r.timed_out
        bad += not good
        print("%-4s %-8s ok %3d fail %d errors %d %s%.0f s  %s" % (r.label, r.mode, oks, len(fails), errors, "" if done else ("TIMED OUT " if r.timed_out else "DID NOT FINISH "), r.seconds, "OK" if good else "FAIL"))
        for line in fails[:5]:
            print("     " + line[:300])
    print("worlds failing: %d of %d; output in %s" % (bad, len(runs), args.out))
    clean = report_processes(mine)
    return 0 if bad == 0 and clean else 1


def bugbash_run(kind, state, scenarios, args):
    name = "%s_%s_%s" % (kind, state, scenarios.replace(",", ""))
    report = os.path.join(args.out, name + ".txt")
    landed = "1" if kind == "landed" else "0"
    env = {"BB_FIXED_START": "1", "BB_LANDED": landed, "BB_MINE": landed, "BB_STATES": state, "BB_SCENARIOS": scenarios,
           "BB_SEED": os.environ.get("BB_SEED", "1"), "BB_LOG": report.replace("\\", "/"),
           "BB_SAVE_DIR": os.path.join(args.out, "saves_" + name).replace("\\", "/")}
    needs = bool(SCENARIOS_NEEDING_RENDERING & {int(s) for s in scenarios.split(",")})
    r = Run(name, ["res://tools/bugbash.tscn"], mode_for(needs), env, args.out, args.timeout)
    r.report = report
    return r


def cmd_bugbash(args):
    if args.scenarios:
        groups = [("landed" if args.landed else "fixed", args.state, args.scenarios)]
    else:
        groups = BUGBASH_GROUPS
    runs = [bugbash_run(k, s, c, args) for k, s, c in groups]
    mine, bad = [], 0
    for r in run_all(runs, args.jobs):
        mine.append(r.pid)
        try:
            with open(r.report, encoding="utf-8", errors="replace") as f:
                lines = f.read().splitlines()
        except OSError:
            lines = []
        total = next((line for line in lines if "total " in line and "categories failing" in line), "")
        problems = [line for line in lines if line.startswith("PROBLEM")]
        errors = r.text().count("SCRIPT ERROR")
        good = "total 0 categories failing" in total and not errors and not r.timed_out
        bad += not good
        print("%-24s %-8s %4.0f s  %s  %s" % (r.label, r.mode, r.seconds, total.replace("SELF-CHECK: ", "") or ("TIMED OUT" if r.timed_out else "no result"), "OK" if good else "FAIL"))
        for line in problems[:6]:
            print("     " + line[:240])
    print("bug-bash groups failing: %d of %d; output in %s" % (bad, len(runs), args.out))
    clean = report_processes(mine)
    return 0 if bad == 0 and clean else 1


def cmd_scene(args):
    # (a scene that runs the game autosaves: into the run's own folder, never the player's saves)
    saves = os.path.join(args.out, "saves_scene").replace("\\", "/")
    r = Run("scene", [args.scene, *args.extra], mode_for(args.render), {"BB_SAVE_DIR": saves}, args.out, args.timeout)
    print("mode: %s" % r.mode)
    execute(r)
    print(r.text())
    print("exit %s%s after %.0f s; output in %s" % (r.code, " (timed out, ended)" if r.timed_out else "", r.seconds, args.out))
    clean = report_processes([r.pid])
    return 0 if r.code == 0 and not r.timed_out and clean else 1


def cmd_import(args):
    r = Run("import", ["--import"], "headless", {}, args.out, args.timeout)
    execute(r)
    errors = [line for line in r.text().splitlines() if "ERROR" in line or "Parse Error" in line]
    for line in errors[:20]:
        print(line)
    print("import (headless): exit %s, %d error line(s)" % (r.code, len(errors)))
    clean = report_processes([r.pid])
    return 0 if r.code == 0 and not errors and clean else 1


def cmd_ps(_args):
    report_processes([])
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--out", default=None, help="folder for output and logs (default: a new one under the temp folder)")
    common.add_argument("--jobs", type=int, default=JOBS)
    common.add_argument("--timeout", type=float, default=2400.0, help="seconds before a run is ended")
    p = sub.add_parser("check", parents=[common])
    p.add_argument("worlds", nargs="*", help="numbers or ranges (default: all)")
    p.set_defaults(fn=cmd_check)
    p = sub.add_parser("bugbash", parents=[common])
    p.add_argument("--scenarios", help="e.g. 9 or 10,11 (default: every group)")
    p.add_argument("--state", default="fresh", choices=["fresh", "big"])
    p.add_argument("--landed", action="store_true")
    p.set_defaults(fn=cmd_bugbash)
    p = sub.add_parser("scene", parents=[common])
    p.add_argument("scene")
    p.add_argument("--render", action="store_true", help="the scene needs rendering: BB_QUIET=1")
    p.add_argument("extra", nargs="*", help="further Godot arguments (after --)")
    p.set_defaults(fn=cmd_scene)
    p = sub.add_parser("import", parents=[common])
    p.set_defaults(fn=cmd_import)
    p = sub.add_parser("ps", parents=[common])
    p.set_defaults(fn=cmd_ps)
    args = parser.parse_args()
    if args.out is None:
        args.out = os.path.join(tempfile.gettempdir(), "colony_runs", "%s_%d" % (time.strftime("%Y%m%d_%H%M%S"), os.getpid()))
    args.out = os.path.abspath(args.out)
    os.makedirs(args.out, exist_ok=True)
    if not os.path.isfile(GODOT):
        sys.exit("Godot not found: %s (set GODOT)" % GODOT)
    sys.stdout.reconfigure(line_buffering=True, errors="replace")
    sys.exit(args.fn(args))


if __name__ == "__main__":
    main()
