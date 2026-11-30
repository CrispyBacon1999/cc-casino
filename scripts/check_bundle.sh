#!/bin/bash
# Build a bundle with release.py, then check it with the casino's own Lua code.
# Run it from the repo root, after npm ci.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# a copy, so the number never ends up in this folder or its dist/
cp -r casino scripts sim "$work/"
(cd "$work" && python3 scripts/release.py 999999 "${GITHUB_SHA:-local}" && mv dist/* . && rm -r dist)
(cd "$work" && python3 sim/casino/make_worlds.py > /dev/null) # it reads the package list too
mkdir "$work/check"
cp scripts/bundle_check/bundle.test.lua "$work/check/"
mkdir -p test-results
npx --no-install craftos-mcp test check --dir "$work" --mc 1.21.1 --timeout 120 \
  --reporter json --out "$PWD/test-results/bundle.json"
(cd "$work" && python3 scripts/check_tests.py "$OLDPWD/test-results/bundle.json" check)
