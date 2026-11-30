#!/usr/bin/env python3
"""Make everything a build publishes, in dist/:

  casino.bundle      every package's program files, with a header
  get.lua            the web installer for this build
  casino-setup.lua   the drag-in file for making install floppies
  build.json         this build's entry for channels.json

  python3 scripts/release.py <build number> <commit>

The bundle is one line, "CASINO1 <header length>", then the header (JSON), then
every file's contents one after another, in the header's order. The same inputs
always make exactly the same bundle.
"""
import hashlib, json, pathlib, re, subprocess, sys

REPO = "CrispyBacon1999/cc-casino"
ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(path):
    return (ROOT / path).read_bytes()


def checksum(b):
    """The same checksum as casino/lib/store.lua."""
    x, y = 1, 0
    for c in b:
        x += c
        y += x
        if y > 1 << 40:
            x, y = x % 65521, y % 65521
    return "%04x%04x" % (y % 65521, x % 65521)


def manifest():
    """The package list from casino/manifest.lua, checked against FILES.md."""
    text = read("casino/manifest.lua").decode()
    lists = {name: re.findall(r'"(casino/[^"]+)"', body)
             for name, body in re.findall(r"^local ([A-Z]+) = \{(.*?)\}", text, re.M | re.S)}
    packages = {}
    for name, role, title, data, reads, groups in re.findall(
            r'^  (\w+) = \{ role = "(\w+)", title = "(\w+)", data = (\d+), reads = (\d+), groups = \{(.*?)\n  \} \} \},',
            text, re.M | re.S):
        shared, own = groups.split("{", 1)
        files = [f for n in re.findall(r"[A-Z]+", shared) for f in lists[n]]
        files += re.findall(r'"(casino/[^"]+)"', own)
        assert len(files) == len(set(files)), f"{name} lists a file twice"
        packages[name] = {"role": role, "title": title, "data": int(data), "reads": int(reads), "files": sorted(files)}

    doc, section = {}, None
    for line in read("casino/FILES.md").decode().splitlines():
        if line.startswith("## "):
            m = re.search(r"`(\w+)`", line)
            section = m and m.group(1)
            if section:
                doc[section] = []
        m = re.match(r"- `/([^`]+)`", line)
        if section and m and "created here" not in line:
            doc[section].append(m.group(1))
    doc.pop("maker")
    assert {n: p["files"] for n, p in packages.items()} == {n: sorted(f) for n, f in doc.items()}, \
        "manifest.lua and FILES.md don't match"
    min_bank = int(re.search(r"^M\.minBank = (\d+)", text, re.M).group(1))
    return packages, min_bank


def slim(path, body):
    """What Manifest.pack does: no indentation or comment lines, but the same line numbers."""
    if path == "casino/config.default.lua":
        return body
    lines = [line.lstrip(b" \t") for line in body.split(b"\n")]
    return b"\n".join(b"" if line.startswith(b"--") else line for line in lines)


def bundle(build, commit):
    packages, min_bank = manifest()
    version = re.search(r'return "([^"]+)"', read("casino/version.lua").decode()).group(1)
    files, bodies = [], []
    for path in sorted({f for p in packages.values() for f in p["files"]}):
        assert re.fullmatch(r"casino/[\w./]+\.lua", path) and ".." not in path, path
        body = read(path)
        if path == "casino/build.lua":
            assert body.count(b"return 0") == 1
            body = body.replace(b"return 0", b"return %d" % build)
        body = slim(path, body)
        files.append({"path": path, "size": len(body), "sum": checksum(body)})
        bodies.append(body)
    header = json.dumps({"build": build, "version": version, "commit": commit, "minBank": min_bank,
                         "packages": packages, "files": files}, sort_keys=True, separators=(",", ":")).encode()
    return b"CASINO1 %d\n" % len(header) + header + b"".join(bodies), version, min_bank


def web_installer(entry):
    """get.lua only installs the bundle with exactly this hash."""
    out = read("scripts/get.lua").decode()
    for name, value in {"BUILD": entry["build"], "VERSION": entry["version"], "SIZE": entry["size"],
                        "SHA256": entry["sha256"], "REPO": REPO,
                        "SHA_LUA": read("casino/lib/sha256.lua").decode()}.items():
        out = out.replace(f"@{name}@", str(value))
    assert not re.search(r"@[A-Z_0-9]+@", out), "a placeholder wasn't filled in"
    return out


def unpack(data):
    first, rest = data.split(b"\n", 1)
    n = int(first.removeprefix(b"CASINO1 "))
    header, pos, out = json.loads(rest[:n]), n, {}
    for f in header["files"]:
        body = rest[pos:pos + f["size"]]
        assert len(body) == f["size"] and checksum(body) == f["sum"], f["path"]
        out[f["path"]] = body
        pos += f["size"]
    assert pos == len(rest), "extra data at the end"
    return header, out


def main():
    build, commit = int(sys.argv[1]), sys.argv[2]
    assert build > 0, "only GitHub Actions makes numbered builds"
    data, version, min_bank = bundle(build, commit)
    header, files = unpack(data)
    for path, body in files.items():
        want = read(path)
        if path == "casino/build.lua":
            want = want.replace(b"return 0", b"return %d" % build)
        assert body == slim(path, want), path
    assert header["build"] == build and files["casino/build.lua"].strip() == b"return %d" % build

    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)
    (dist / "casino.bundle").write_bytes(data)
    entry = {"build": build, "version": version, "size": len(data), "sha256": hashlib.sha256(data).hexdigest(),
             "minBank": min_bank, "data": {name: p["data"] for name, p in header["packages"].items()}}
    (dist / "get.lua").write_text(web_installer(entry))
    (dist / "build.json").write_text(json.dumps(entry) + "\n")
    subprocess.run([sys.executable, "sim/casino/make_bundle.py", str(build)], cwd=ROOT, check=True)
    print(f"casino.bundle: {len(files)} files, {entry}")


if __name__ == "__main__":
    main()
