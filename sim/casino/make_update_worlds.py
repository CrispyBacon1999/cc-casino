#!/usr/bin/env python3
"""Make everything for testing remote updates with several emulated computers.

Output goes to sim/casino/out/update/ (safe to delete). Run from the repo root.
Each computer gets its folder there, which has:
  casino/    build 101, as the installer leaves it
  www/       the pretend downloads: builds 102 to 105, and channels.json
  seed.lua   run this once ("seed"): it makes the computer's saved data, then reboots

The only change to the casino's code is where downloads come from, because the
emulator can't reach a local web server. Builds: 102 and 103 are good, tables
crash on 104, and the bank crashes on 105.
  python3 sim/casino/make_update_worlds.py [build for the stable channel, or 102]
"""
import json, pathlib, shutil, subprocess, sys, tempfile

sys.path.insert(0, "scripts")
import release

OUT = pathlib.Path("sim/casino/out/update")
STABLE = int(sys.argv[1]) if len(sys.argv) > 1 else 102
COMPUTERS = {"bank": ["bank"], "atm": ["atm"], "roulette": ["roulette"], "craps": ["craps"]}

DOWNLOAD = '''function Updater:download(url)
  sleep(1)
  local f = fs.open("/www/" .. (url:match("build%-%d+") or "channels.json"), "rb")
  if not f then return nil, "Not found" end
  local s = f.readAll()
  f.close()
  return s
end
function Updater:realDownload(url)'''


def edit(path, old, new):
    s = path.read_text()
    assert s.count(old) == 1, (path, old)
    path.write_text(s.replace(old, new))


def make(build):
    """Build a changed copy of the casino. Returns the bundle and its channel entry."""
    with tempfile.TemporaryDirectory() as tmp:
        tree = pathlib.Path(tmp)
        for d in ("casino", "scripts", "sim"):
            shutil.copytree(d, tree / d, ignore=shutil.ignore_patterns("out", "previews", "__pycache__"))
        edit(tree / "casino/lib/updater.lua", "function Updater:download(url)", DOWNLOAD)
        if build == 104:
            edit(tree / "casino/table/runtime.lua", "function Runtime.run(node)\n", 'function Runtime.run(node)\n  error("build 104 is broken")\n')
        if build == 105:
            edit(tree / "casino/bank/console.lua", "function Console.run()\n", 'function Console.run()\n  error("build 105 is broken")\n')
        subprocess.run([sys.executable, "scripts/release.py", str(build), "test"], cwd=tree, check=True, stdout=subprocess.DEVNULL)
        return (tree / "dist/casino.bundle").read_bytes(), json.loads((tree / "dist/build.json").read_text())


def lua(v):
    if isinstance(v, dict):
        return "{" + ",".join('["%s"]=%s' % (k, lua(x)) for k, x in v.items()) + "}"
    if isinstance(v, list):
        return "{" + ",".join(lua(x) for x in v) + "}"
    return json.dumps(v)


shutil.rmtree(OUT, ignore_errors=True)
builds = {n: make(n) for n in range(101, 106)}
channels = {"stable": builds[STABLE][1], "beta": builds[103][1], "nightly": builds[104][1]}
header, files = release.unpack(builds[101][0])
for name, packages in COMPUTERS.items():
    home = OUT / name
    record = {"role": header["packages"][packages[0]]["role"], "version": header["version"], "build": 101, "packages": {}}
    for p in packages:
        info = header["packages"][p]
        record["packages"][p] = {"version": header["version"], "build": 101, "data": info["data"], "reads": info["reads"], "files": info["files"]}
        for path in info["files"]:
            (home / path).parent.mkdir(parents=True, exist_ok=True)
            (home / path).write_bytes(files[path])
    www = home / "www"
    www.mkdir()
    for n in range(102, 106):
        (www / f"build-{n}").write_bytes(builds[n][0])
    (www / "channels.json").write_text(json.dumps(channels))
    (home / "installed.txt").write_text(lua(record))
    shutil.copy("sim/casino/update_seed.lua", home / "seed.lua")
    print(name, len([f for f in home.rglob("*") if f.is_file()]), "files")
