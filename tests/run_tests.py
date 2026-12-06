"""Runs all tests: the mod's Lua suites (in Lua 5.4 via lupa, with a mocked
UE4SS API) and the extractor's Python tests.

  python tests/run_tests.py                 unit tests
  python tests/run_tests.py --game DIR      + integration tests against the game files
  python tests/run_tests.py --save FILE     + reading a real World0.sav
  python tests/run_tests.py -k menu         only suites / tests whose name contains "menu"

Environment variables QD_GAME_DIR and QD_SAVE work too.
"""
from __future__ import annotations

import argparse
import glob
import os
import sys
import tempfile
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPTS = os.path.join(ROOT, "mod", "Completionist", "Scripts")
LUA_TESTS = os.path.join(ROOT, "tests", "lua")
PY_TESTS = os.path.join(ROOT, "tests", "py")
STATE_DIR = tempfile.mkdtemp(prefix="qd_completionist_tests_")


def fwd(p: str) -> str:
    return p.replace("\\", "/")


def run_lua_file(path: str, save: str, pattern: str) -> list[dict]:
    from lupa import lua54

    L = lua54.LuaRuntime(unpack_returned_tuples=True)
    g = L.globals()
    g.SCRIPTS, g.TESTS, g.TESTFILE, g.QD_SAVE = fwd(SCRIPTS), fwd(LUA_TESTS), fwd(path), fwd(save or "")
    # files the mod writes (hidden categories, self-test results) go to a temp folder, not the project
    g.CM_STATE_DIR = fwd(STATE_DIR)
    results = L.execute("""
        package.path = TESTS .. "/?.lua;" .. SCRIPTS .. "/?.lua;" .. package.path
        local T = require("runner")
        local ok, err = xpcall(dofile, debug.traceback, TESTFILE)
        if not ok then
            table.insert(T.results, { suite = "load", name = TESTFILE, ok = false, err = tostring(err) })
        end
        return T.results
    """)
    out = []
    for i in range(1, len(results) + 1):
        r = results[i]
        full = f"{r['suite']} > {r['name']}"
        if pattern and pattern.lower() not in (os.path.basename(path) + " " + full).lower():
            continue
        out.append({"name": full, "ok": bool(r["ok"]), "err": r["err"]})
    return out


def run_lua(save: str, pattern: str) -> tuple[int, int]:
    passed = failed = 0
    for path in sorted(glob.glob(os.path.join(LUA_TESTS, "test_*.lua"))):
        t0 = time.time()
        res = run_lua_file(path, save, pattern)
        if not res:
            continue
        p = sum(r["ok"] for r in res)
        f = len(res) - p
        passed, failed = passed + p, failed + f
        print(f"  {'ok  ' if not f else 'FAIL'} {os.path.basename(path):<22} {p:3d} passed  {f:2d} failed  ({time.time() - t0:.2f}s)")
        for r in res:
            if not r["ok"]:
                print(f"       x {r['name']}")
                for line in str(r["err"]).splitlines()[:8]:
                    print(f"           {line}")
    return passed, failed


def run_python(pattern: str) -> tuple[int, int]:
    sys.path.insert(0, os.path.join(ROOT, "extractor"))
    sys.path.insert(0, PY_TESTS)
    loader = unittest.TestLoader()
    if pattern:
        loader.testNamePatterns = [f"*{pattern}*"]
    suite = loader.discover(PY_TESTS, pattern="test_*.py", top_level_dir=PY_TESTS)
    result = unittest.TextTestRunner(verbosity=1, stream=sys.stdout).run(suite)
    failed = len(result.failures) + len(result.errors)
    return result.testsRun - failed - len(result.skipped), failed


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--game", default=os.environ.get("QD_GAME_DIR", ""), help="game folder for integration tests")
    ap.add_argument("--save", default=os.environ.get("QD_SAVE", ""), help="World0.sav for integration tests")
    ap.add_argument("-k", default="", help="only run tests whose name contains this")
    args = ap.parse_args()
    if args.game:
        os.environ["QD_GAME_DIR"] = args.game
    if args.save:
        os.environ["QD_SAVE"] = args.save

    print("Lua (mod, mocked UE4SS):")
    lp, lf = run_lua(args.save, args.k)
    print("\nPython (extractor):")
    pp, pf = run_python(args.k)
    print(f"\nTOTAL: {lp + pp} passed, {lf + pf} failed")
    return 1 if lf or pf else 0


if __name__ == "__main__":
    sys.exit(main())
