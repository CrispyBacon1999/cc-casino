#!/usr/bin/env python3
"""Update the `channels` branch. It holds channels.json (the build each channel
points to) and builds/<number>.json (each build's size and hash, saved when it
was published and never changed).

  channels.py record  <build.json>                        a new build: save it, and point nightly to it
  channels.py promote <build> <beta|stable> <bundle>      point a channel to a published build

Run it in a checkout that can push. If someone else pushes first, it starts
again from their version.
"""
import hashlib, json, pathlib, subprocess, sys, tempfile

BRANCH = "channels"


def git(*args, cwd=None, check=True):
    return subprocess.run(["git", *args], cwd=cwd, check=check, text=True, stdout=subprocess.PIPE).stdout.strip()


def record(tree, entry):
    """Save a build, then point nightly to it, unless nightly is already newer."""
    saved = tree / "builds" / f"{entry['build']}.json"
    if saved.exists():
        if json.loads(saved.read_text()) != entry:
            sys.exit(f"Build {entry['build']} was already published with different files.")
    else:
        saved.parent.mkdir(exist_ok=True)
        saved.write_text(json.dumps(entry) + "\n")
    channels = load(tree)
    if channels.get("nightly", {}).get("build", 0) >= entry["build"]:
        print("Nightly is already on this build or a newer one.")
    else:
        channels["nightly"] = entry
        store(tree, channels)


def promote(tree, build, channel, data):
    """Point beta or stable to a published build, if its bundle hasn't changed."""
    if channel not in ("beta", "stable"):
        sys.exit("Only beta and stable can be promoted to.")
    saved = tree / "builds" / f"{build}.json"
    if not saved.exists():
        sys.exit(f"Build {build} hasn't been published.")
    entry = json.loads(saved.read_text())
    if entry["build"] != build or len(data) != entry["size"] or hashlib.sha256(data).hexdigest() != entry["sha256"]:
        sys.exit(f"Build {build}'s bundle has changed since it was published. Nothing was promoted.")
    channels = load(tree)
    channels[channel] = entry
    store(tree, channels)


def load(tree):
    f = tree / "channels.json"
    return json.loads(f.read_text()) if f.exists() else {}


def store(tree, channels):
    (tree / "channels.json").write_text(json.dumps(channels, indent=2, sort_keys=True) + "\n")


def update(message, change):
    for attempt in range(5):
        with tempfile.TemporaryDirectory() as tmp:
            tree = pathlib.Path(tmp) / "tree"
            if git("ls-remote", "--heads", "origin", f"refs/heads/{BRANCH}"):
                git("fetch", "--depth=1", "origin", f"+refs/heads/{BRANCH}:refs/remotes/origin/{BRANCH}")
                git("worktree", "add", "--detach", str(tree), f"refs/remotes/origin/{BRANCH}")
            else:
                git("worktree", "add", "--detach", str(tree))
                git("checkout", "--orphan", f"new-{BRANCH}-{attempt}", cwd=tree)
                git("rm", "-rfq", ".", cwd=tree)
            try:
                change(tree)
                git("add", "-A", cwd=tree)
                if not git("status", "--porcelain", cwd=tree):
                    print("Nothing to change.")
                    return
                git("-c", "user.name=github-actions[bot]",
                    "-c", "user.email=41898282+github-actions[bot]@users.noreply.github.com",
                    "commit", "-qm", message, cwd=tree)
                # never forced, so it fails if the branch moved
                if subprocess.run(["git", "push", "origin", f"HEAD:refs/heads/{BRANCH}"], cwd=tree).returncode == 0:
                    print((tree / "channels.json").read_text())
                    return
            finally:
                git("worktree", "remove", "--force", str(tree), check=False)
    sys.exit("Couldn't update the channels branch.")


def main():
    if sys.argv[1:2] == ["record"] and len(sys.argv) == 3:
        entry = json.loads(pathlib.Path(sys.argv[2]).read_text())
        update(f"Build {entry['build']}: nightly", lambda tree: record(tree, entry))
    elif sys.argv[1:2] == ["promote"] and len(sys.argv) == 5:
        build, channel = int(sys.argv[2]), sys.argv[3]
        data = pathlib.Path(sys.argv[4]).read_bytes()
        update(f"Build {build}: {channel}", lambda tree: promote(tree, build, channel, data))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
