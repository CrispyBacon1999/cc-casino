#!/usr/bin/env python3
"""Check emulator test results. Don't rely only on the test command's exit code:
a file that stops early can still be reported as passed.

  python3 scripts/check_tests.py test-results/results.json [tests]
"""
import json, pathlib, re, sys


def problems(results, tests):
    """Everything wrong with these results. An empty list means they're good."""
    tests = pathlib.Path(tests)
    files = [tests] if tests.is_file() else sorted(tests.rglob("*.test.lua"))
    want = {f.as_posix(): len(re.findall(r"^\s*T\.test\(", f.read_text(), re.M)) for f in files}
    out, seen = [], set()
    if not want:
        out.append("no test files found")
    for f in results.get("files", []):
        name = f.get("file")
        if name in seen:
            out.append(f"{name}: listed twice")
        seen.add(name)
        if name not in want:
            out.append(f"{name}: not one of the test files")
            continue
        if f.get("status") != "passed":
            out.append(f"{name}: status is {f.get('status')}")
        done = f.get("tests", [])
        good = [t for t in done if t.get("passed") is True and not t.get("skipped")]
        for t in done:
            if t not in good:
                out.append(f"{name}: failed or skipped: {t.get('name')}")
        if want[name] == 0 or len(good) != want[name]:
            out.append(f"{name}: {len(good)} tests passed, but it has {want[name]}")
    out += [f"{name}: didn't run" for name in want if name not in seen]
    if results.get("failed") != 0:
        out.append(f"failed count is {results.get('failed')}")
    if results.get("notRun"):
        out.append(f"not run: {results['notRun']}")
    if results.get("passed") != sum(want.values()):
        out.append(f"{results.get('passed')} passed in total, but there are {sum(want.values())} tests")
    return out


def main():
    path = sys.argv[1]
    tests = sys.argv[2] if len(sys.argv) > 2 else "tests"
    try:
        results = json.loads(pathlib.Path(path).read_text())
    except (OSError, ValueError) as e:
        sys.exit(f"Can't read the test results: {e}")
    bad = problems(results, tests)
    for b in bad:
        print("PROBLEM:", b)
    if bad:
        sys.exit(1)
    print(f"All good: {len(results['files'])} files, {results['passed']} tests.")


if __name__ == "__main__":
    main()
