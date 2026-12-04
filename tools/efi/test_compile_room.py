#!/usr/bin/env python3
"""The checks agg.compiled makes before and during a compile (issue #3), without compiling: the
memory and disk readings and the compiler are stubbed, so this runs in a second on any host.

  - Where the host reports memory (Linux), debtor_k2_m16384 is not started with less than
    MEMORY_TO_COMPILE_GB of available memory plus free swap, and is started with more, whatever
    the free disk.
  - Where it does not (macOS), that circuit asks for DISK_TO_COMPILE_GB of free disk instead.
  - debtor_k1_m32768 keeps its disk check on every host.
  - A running compile is stopped when memory plus swap falls under MEMORY_FLOOR_GB.
  - free_memory_gb adds MemAvailable and SwapFree from /proc/meminfo.

Run from anywhere:  python3 tools/efi/test_compile_room.py
"""
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import agg  # noqa: E402


class Started(Exception):
    """The checks let the compile start."""


def refuse_to_compile(*a, **k):
    raise Started()


class EndlessCompile:
    """A compiler that never finishes on its own."""
    returncode = None

    def __init__(self, *a, **k):
        self.killed = False

    def communicate(self, timeout=None):
        if self.killed:
            return "", ""
        raise subprocess.TimeoutExpired("nargo", timeout)

    def kill(self):
        self.killed = True


def attempt(name, memory, disk, popen=refuse_to_compile):
    """What compiled(name) does with this much memory+swap (None: not reported) and free disk."""
    agg._compiled.clear()
    agg.free_memory_gb = lambda: memory
    agg.free_disk_gb = lambda: disk
    agg.subprocess.Popen = popen
    real_exists = agg.os.path.exists
    agg.os.path.exists = lambda p: False if p.endswith(f"{name}.json") else real_exists(p)
    try:
        agg.compiled(name)
        return "compiled"
    except Started:
        return "started"
    except agg.NoRoom as e:
        return f"not started: {e}"
    except agg.StepFailed as e:
        return f"failed: {e}"
    finally:
        agg.os.path.exists = real_exists


def meminfo(text):
    with tempfile.NamedTemporaryFile("w", suffix=".meminfo", delete=False) as f:
        f.write(text)
    try:
        return agg.free_memory_gb(f.name)
    finally:
        os.remove(f.name)


def main():
    real = (agg.free_memory_gb, agg.free_disk_gb, agg.subprocess.Popen)
    read_meminfo = agg.free_memory_gb
    cases = []
    try:
        cases += [
            ("Linux, 26 GiB memory+swap: k2_m16384 not started",
             attempt("debtor_k2_m16384", 26, 100).startswith("not started")
             and "memory and swap" in attempt("debtor_k2_m16384", 26, 100)),
            ("Linux, 28 GiB memory+swap, 5 GiB disk: k2_m16384 started",
             attempt("debtor_k2_m16384", 28, 5) == "started"),
            ("macOS, 31 GiB disk: k2_m16384 not started",
             attempt("debtor_k2_m16384", None, 31).startswith("not started")
             and "asks for 32" in attempt("debtor_k2_m16384", None, 31)),
            ("macOS, 26 GiB disk, as on the M3 on 3 Dec: k2_m16384 not started",
             attempt("debtor_k2_m16384", None, 26).startswith("not started")),
            ("macOS, 33 GiB disk: k2_m16384 started",
             attempt("debtor_k2_m16384", None, 33) == "started"),
            ("Linux, 29 GiB disk: k1_m32768 still not started",
             attempt("debtor_k1_m32768", 60, 29).startswith("not started")),
            ("Linux, a circuit without a check starts with little room",
             attempt("agg_leaf_k10", 3, 13) == "started"),
            ("a compile is stopped when memory+swap falls under the floor",
             attempt("agg_leaf_k10", 1.5, 100, EndlessCompile).startswith("failed")
             and "memory and swap fell under" in attempt("agg_leaf_k10", 1.5, 100, EndlessCompile)),
        ]
    finally:
        agg.free_memory_gb, agg.free_disk_gb, agg.subprocess.Popen = real
    cases += [
        ("meminfo: MemAvailable + SwapFree",
         read_meminfo is real[0]
         and meminfo("MemTotal: 1 kB\nMemAvailable: 1048576 kB\nSwapFree: 2097152 kB\n") == 3.0),
        ("meminfo: no swap line counts as no swap",
         meminfo("MemAvailable: 1048576 kB\n") == 1.0),
        ("meminfo: no MemAvailable is not reported", meminfo("MemTotal: 1 kB\n") is None),
        ("meminfo: no file is not reported", agg.free_memory_gb("/nonexistent/meminfo") is None),
    ]
    failed = 0
    for what, ok in cases:
        print(("ok    " if ok else "WRONG ") + what)
        failed += not ok
    print("all cases behave as required" if not failed else f"{failed} case(s) WRONG")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
