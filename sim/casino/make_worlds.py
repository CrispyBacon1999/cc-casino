#!/usr/bin/env python3
"""Make emulator worlds of EMPTY computers with a casino install floppy ready.

The floppy has the same contents that casino/mkdisk.lua writes. Output goes to
sim/casino/out/ (safe to delete). Run from the repo root.
"""
import json, os, re, sys

def checksum(b):
    a, c = 1, 0
    for i in range(0, len(b), 64):
        for ch in b[i:i + 64]:
            a += ch
            c += a
        a, c = a % 65521, c % 65521
    return "%04x%04x" % (c, a)

def read(p):
    with open(p, "rb") as f:
        return f.read()

def pack(path, b):  # the same slimming as casino/manifest.lua
    if path == "casino/config.default.lua":
        return b
    lines = [l.lstrip(b" \t") for l in b.split(b"\n")]
    return b"\n".join(b"" if l.startswith(b"--") else l for l in lines)

def compress(s):  # the same as casino/archive.lua
    out, d, n, code = bytearray(), {}, 256, None
    for b in s:
        if code is None:
            code = b
        elif code * 256 + b in d:
            code = d[code * 256 + b]
        else:
            out += bytes((code // 128, code % 128))
            if n < 16384:
                d[code * 256 + b] = n
                n += 1
            else:
                d, n = {}, 256
            code = b
    if code is not None:
        out += bytes((code // 128, code % 128))
    return bytes(out)

def groups():
    src = read("casino/manifest.lua").decode()
    def names(text):
        return re.findall(r'"((?:casino|reactor)/[^"]+)"', text)
    shared = names(re.search(r"local SHARED = \{(.*?)\n\}", src, re.S).group(1))
    screen = names(re.search(r"local SCREEN = \{(.*?)\}", src, re.S).group(1))
    table = names(re.search(r"local TABLE = \{(.*?)\}", src, re.S).group(1))
    out = {}
    for name, role, title, body in re.findall(
            r'(\w+) = \{ role = "(\w+)", title = "([^"]+)", groups = \{(.*?)\n  \} \} \}', src, re.S):
        files = (shared if "SHARED" in body else []) + (screen if "SCREEN" in body else []) + \
            (table if "TABLE" in body else []) + names(body)
        out[name] = (role, title, sorted(files))
    return out

def disk(pkg, old=None):
    """old: pretend to be an earlier release, to test updates."""
    role, title, files = groups()[pkg]
    version = re.search(r'return "([^"]+)"', read("casino/version.lua").decode()).group(1)
    d, rec, bodies = {}, [], []
    for f in files:
        b = pack(f, read(f))
        if old and f == "casino/version.lua":
            b = b.replace(version.encode(), old.encode())
        bodies.append(b)
        rec.append('{path="%s",size=%d,sum="%s"}' % (f, len(b), checksum(b)))
    d["files.dat"] = compress(b"".join(bodies)).decode("ascii")
    d["archive.lua"] = read("casino/archive.lua").decode()
    d["install.lua"] = read("casino/install.lua").decode()
    d["package.dat"] = '{package="%s",role="%s",title="%s",version="%s",files={%s}}' % (
        pkg, role, title, old or version, ",".join(rec))
    return d

def world(pkg, cid, seed, peripherals):
    return {
        "computerId": cid, "seed": seed, "position": {"x": cid * 20, "y": 70, "z": 0},
        # an empty computer: only this unused note is copied onto it
        "deploy": [{"from": "casino/version.lua", "to": "note.txt"}],
        "disks": {"90": disk(pkg)},
        "peripherals": [{"name": "top", "type": "modem", "kind": "ender"},
                        {"name": "drive_0", "type": "drive"}] + peripherals,
    }

def chest(name, items):
    return {"name": name, "type": "minecraft:chest", "size": 27, "items": items}

os.makedirs("sim/casino/out", exist_ok=True)
worlds = {
    "bank": world("bank", 1, 11, []),
    "atm": world("atm", 2, 22, [
        chest("minecraft:chest_0", {"1": {"name": "minecraft:diamond", "count": 40},
                                    "2": {"name": "minecraft:dirt", "count": 3},
                                    "3": {"name": "minecraft:gold_ingot", "count": 10}}),
        chest("minecraft:chest_1", {}),
        chest("minecraft:chest_2", {"1": {"name": "minecraft:iron_ingot", "count": 64}})]),
    "roulette": world("roulette", 3, 33, [
        {"name": "drive_1", "type": "drive"}, {"name": "drive_2", "type": "drive"},
        {"name": "speaker_0", "type": "speaker"}]),
}
worlds["craps"] = world("craps", 4, 44, [
    {"name": "drive_1", "type": "drive"}, {"name": "drive_2", "type": "drive"},
    {"name": "speaker_0", "type": "speaker"}])
worlds["blackjack"] = world("blackjack", 6, 66, [
    {"name": "drive_1", "type": "drive"}, {"name": "drive_2", "type": "drive"},
    {"name": "speaker_0", "type": "speaker"}])
# All three games on one computer, one seat each. Disk 89 is an older roulette
# release; 90 to 92 are the new roulette, craps and blackjack disks.
worlds["all"] = world("roulette", 5, 55, [
    {"name": "drive_%d" % i, "type": "drive"} for i in (1, 2, 3)] + [
    {"name": "speaker_%d" % i, "type": "speaker"} for i in (0, 1, 2)])
worlds["all"]["disks"].update({"89": disk("roulette", "0.3.0"), "91": disk("craps"), "92": disk("blackjack")})
for name, w in worlds.items():
    with open("sim/casino/out/%s.world.json" % name, "w") as f:
        json.dump(w, f)
    print(name, len(w["disks"]["90"]), "files on the disk,", sum(map(len, w["disks"]["90"].values())), "bytes")
