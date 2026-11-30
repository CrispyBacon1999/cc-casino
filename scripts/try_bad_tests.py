#!/usr/bin/env python3
"""Run each deliberately bad test in the emulator, and check that check_tests.py
rejects its results. Run from the repo root, after npm ci."""
import json, pathlib, subprocess, sys
from check_tests import problems

OUT = pathlib.Path("test-results/bad")
OUT.mkdir(parents=True, exist_ok=True)
missed = []
files = sorted(pathlib.Path("scripts/bad_tests").glob("*.test.lua"))
assert len(files) == 4, "expected 4 bad tests"
for f in files:
    out = OUT / (f.name + ".json")
    out.unlink(missing_ok=True)
    run = subprocess.run(
        ["npx", "--no-install", "craftos-mcp", "test", f.as_posix(), "--mc", "1.21.1",
         "--timeout", "20", "--reporter", "json", "--out", str(out)],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if not out.exists():
        print(run.stdout)
        sys.exit(f"{f}: the emulator didn't write any results, so this proves nothing")
    results = json.loads(out.read_text())
    # It must have really run: the first test in each file passes.
    ran = [t for r in results["files"] for t in r.get("tests", []) if t.get("passed")]
    if not ran:
        print(json.dumps(results, indent=1))
        sys.exit(f"{f}: its good test didn't pass, so this proves nothing")
    found = problems(results, f)
    print(f"{f.name}: command exit code {run.returncode}; " + ("rejected: " + found[0] if found else "NOT REJECTED"))
    if not found:
        missed.append(f.name)
if missed:
    sys.exit("check_tests.py accepted bad results: " + ", ".join(missed))
