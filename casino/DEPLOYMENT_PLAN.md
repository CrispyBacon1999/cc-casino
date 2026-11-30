# Casino deployment plan

Status: **phases 1 to 4 are built and tested in the emulator.** Nothing has been tested in game. Nothing has been promoted to beta or stable, so the bank has nothing to install unless it's switched to nightly. Phase 5 is next. The rest of this file is the original plan. These parts changed:

- **File replacement:** all of it is in `/startup.lua`. The floppy, web and remote installers load the same code, so there's only one version to test.
- **Web installer:** it updates every casino package on the computer, instead of refusing a mix or being run once for each package.
- **Testing failures:** instead of temporary branches, every Actions run feeds the checker four bad tests (failing, hanging, stopping early and skipped). Publishing needs that job to pass. Skipped tests are the reason for checking more than the exit code: 0.7.1 exits with 0 for them.
- **Promote:** each build's size and hash are saved in `builds/` on the `channels` branch when it's published. Promote refuses a build whose bundle has changed since then.
- **Pausing a table:** bets already placed are still played, and only new chips are blocked. UNDO can't bring chips back after CLEAR. Craps doesn't roll while only bets that stay up are left.
- **ATM:** the 60 seconds also start when a card is put in, not just at the last touch.
- **Emulator HTTP:** it works on this PC. Build 3's web installer worked from GitHub in the emulator. The updater was also tested with that download, including replacing the files and undoing it. That was on one computer, without a bank.

**Emulator tests with several computers:** a bank, an ATM, and roulette and craps tables, using `make_update_worlds.py`. Only the download was simulated: each computer read its builds from a folder.
- Two updates in a row, with a 5-credit craps bet up the whole time. The bet survived, and the books balanced.
- During the second update, the bank restarted while waiting for the first table to be checked. Craps was offline, and updated when it came back.
- **Broken table build:** the bank restarted during its health check, and the tables stayed paused. Roulette crashed three times and went back to its old build by itself. The update stopped, so the ATM and craps didn't get that build. The books still balanced.
- **Broken bank build:** the bank went back to its old build and stopped the update, and the table's pause ended.
- **Speed (five roulette seats):** it prepared a whole build 36 times during play. No frames were skipped, the slowest frame stayed at 22 ms, and the slowest touch took 15 ms instead of 5. Craps and blackjack weren't timed during an update.
- **Storage:** worked out from file sizes, because emulated computers have 25 MB instead of 1 MB. All three games on one computer is the tightest: its files, the new build, a backup and spare space need about 826 KB.

**Still to do:**
1. Do the phase 0 download check on the server. It must allow `release-assets.githubusercontent.com` too.
2. Protect `main`, the `channels` branch and the `build-*` tags on GitHub, and check that the release workflows still work. Nothing has been set up yet.
3. Test going from 0.8.0 to 0.9.0 in a test world on the server, then two remote updates and a failed one. Include the parts of section 6's list that the emulator tests don't cover. Examples are updates during real play and ATM transactions, and real GitHub failures.
4. Run the Promote workflow for the first time, then go live (phase 5).

## The short version

1. **Move the casino to its own public GitHub repo**, `cc-casino`.
2. **Every push to `main` becomes a numbered build.** GitHub Actions checks it, packs it and publishes it as a GitHub release.
3. **Stable, beta and nightly each point to a build. They aren't separate code branches.** A push updates nightly. Promoting a build points beta or stable to that same build. This makes three channels cheap, and stable gets exactly the files you tested on beta.
4. **You start updates from the bank.** The bank tells each computer which build to install in the signed check-in reply it already sends every 5 seconds. The computer downloads the build from GitHub, checks it, waits for a safe moment, restarts into it, and can undo a failed update when that's safe.
5. **Each existing computer needs one last visit** to install the updater. We should test the updater thoroughly first, because a mistake in it could mean another round of visits.

After that, a normal release looks like this:

> push to `main` → try it on a test table → promote it to stable → at the bank, press **U** and approve

## What changes

| | Now | With this plan |
|---|---|---|
| Release | Rebuild `dist/casino-setup.lua`, drag it in, remake up to 5 floppies | `git push`, then promote the build |
| Update a computer | Go there, press Q, use a floppy for each package, reboot | Approve it at the bank |
| Install a new computer | Install floppy + key disk | One `wget run` command + key disk |
| See what's installed | Computers send their version, but there's no update page | Bank page with each computer's build and update status |
| Bad release | Fix it and visit again | Automatic undo when safe. Otherwise, the rollout stops |
| History | None: the project isn't a git repo yet | Full git history and numbered builds |

Key disks stay. Keys are created at the bank and **must never go through GitHub**. Install floppies also stay, as a fallback for when GitHub is down or HTTP is off.

---

## 1. Split the repo (done)

The first commit is the exact 0.8.0 source. The next one makes the changes below and sets the version to 0.9.0, so the new files can't be mistaken for 0.8.0. The rest of this section is the original plan.

The only file the casino needs from the reactor project is `reactor/sha256.lua`, used by `lib/net.lua` and `lib/rng.lua`.

**Goes to `cc-casino`:** `casino/`, `tests/casino_*.test.lua`, `sim/casino/` (without its generated `out/` folder), `.mcp.json` and the casino section of the README.
**Stays in `cc-reactor`:** the reactor, spawner, relay, pocket and glasses programs, with their tests and simulations. They keep their own `sha256.lua`.

Changes to make during the split:
- Copy `sha256.lua` to `casino/lib/sha256.lua`. Update `net.lua`, `rng.lua`, `manifest.lua`, `FILES.md`, `make_bundle.py`, `make_worlds.py` and the tests that use the old path.
- Stop keeping `dist/` in the repo. GitHub will build it.
- Add a `.gitignore` for `dist/`, `sim/casino/out/`, `casino/config.lua` and `casino_data/`. The last two can hold your settings or keys, so they must never be committed.
- The installer only removes old files inside `casino/`, so `/reactor/sha256.lua` will be left on existing computers. It's harmless.

**Why public:** computers can then download builds without a login. With a private repo, every in-game computer would need a GitHub token, and anyone who got into one could steal it. Nothing in the security design depends on the code being secret: keys and random seeds are created in game. Check the first commit for secrets before pushing it.

## 2. Builds and channels

### One build number for everything

The current version numbers **won't work for betas**:
- **The installer thinks `0.9.0-beta.1` is newer than `0.9.0`.** It reads them as `0.9.0.1` and `0.9.0`. I ran its comparison code to confirm this. It would refuse to move a computer from that beta to the finished release.
- The bank cuts reported versions to 12 characters, so `0.9.0-beta.10` would look like `0.9.0-beta.1`.
- Two nightly builds could both be `0.9.0`. `main.lua` only compares versions, so it wouldn't notice a mix of the two on one computer.

**Fix:** keep `0.9.0` as the name people see, and add a build number that only goes up (`casino/build.lua`, filled in by GitHub Actions). Use it to choose the newer build and make sure all the packages on a computer match. Use the release workflow's run number, and don't recreate that workflow later, because its numbering would restart. Local builds use 0 and can't be published. Installs from before this change have no build number, so the installer still compares their versions.

### What gets published

Each build is a release tagged `build-142`, for example, and never changes after publishing. It contains:
- **`casino.bundle`**: every package's program files, plus a header with the build number, version, commit, package lists, file sizes and checksums, data versions (section 5) and the oldest bank build it works with. Each computer saves only the files it needs.
- **`get.lua`**: the web installer.
- **`casino-setup.lua`**: today's drag-in file for making floppies.

Using one bundle means a computer with several games can't end up with mismatched packages. One SHA-256 hash covers all the files **and** the header. Measured with the current code, using the same comment and indent stripping as the install disks:

| 48 program files | Size | SHA-256 time |
|---|---|---|
| **Uncompressed (recommended)** | **298 KB** | **485 ms** |
| Compressed with the floppy code | 161 KB | 265 ms, plus 66 ms to unpack |

These times are from the emulator, so they may differ in game. Compression isn't worth the extra code here. Either way, hashing it all at once would make a table stutter, so **the updater has to hash in small pieces and yield between them**. That means adding an incremental version of `sha256`.

CC:Tweaked's documentation shows a 16 MB download limit, far above this. A computer has 1 MB of storage by default. Don't save the whole bundle: save only the files the computer needs, and check there's room for both the new files and a backup first.

### Channels

A small `channels.json` on its own `channels` branch lists each channel's build, version, bundle size and SHA-256:

```json
{
  "nightly": { "build": 145, "version": "0.9.1", "size": 298000, "sha256": "..." },
  "beta":    { "build": 142, "version": "0.9.1", "size": 297500, "sha256": "..." },
  "stable":  { "build": 137, "version": "0.9.0", "size": 296800, "sha256": "..." }
}
```

| Channel | Updated by | Use it for |
|---|---|---|
| nightly | every push to `main` that passes the checks | a test world |
| beta | you, with the **Promote** workflow | one real table |
| stable | you, with the **Promote** workflow | the bank, the ATMs and the other tables |

"Nightly" really means "latest push", so it doesn't need a schedule. **Promote** asks for a build and a channel, and only changes `channels.json`. It never rebuilds anything.

**Why not a branch for each channel?** You'd have to keep merging between them, and each merge could create code that was never tested. Pointers give you the same three channels with less work. You can still use short-lived branches for unfinished features.

**Nightly needs its own bank.** Using a separate channel on one table doesn't isolate it: that table still uses real balances. Test nightly in a separate world, or with a separate bank and its own keys. Never copy the live `casino_data` there.

### Checks before publishing

1. Check that every Lua file compiles, and that the manifest and `FILES.md` match.
2. Build the bundle, unpack it and compare every file.
3. Run the full emulator suite (below). **A build is only published if every test passes.**

### Running the emulator in GitHub Actions

`craftos-mcp` officially supports this. I ran all 17 casino test files in the local emulator with **one shared setup: all 210 tests passed**. The slowest file took 92 seconds. I haven't run the command-line version or tried it in Actions, so the first Actions run still has to confirm this.

| Need | Details |
|---|---|
| Runner | `ubuntu-latest`, x64. The engine is already built and runs without a screen, so it doesn't need Minecraft, Java, a compiler or a virtual display. On Linux it needs glibc 2.34 and libstdc++ `GLIBCXX_3.4.30` or newer, which Ubuntu 22.04 and 24.04 have |
| Node.js | 22 or newer. Python, which is already on the runner, builds the bundle |
| `craftos-mcp` | **0.7.1**, the version tested here. Add it to `package.json` as an exact development dependency, commit `package-lock.json` and install with `npm ci`. Change `.mcp.json` to 0.7.1 too: it currently has no set version, so local and Actions tests could end up on different ones |
| Downloads | npm (the package), GitHub (the engine) and Modrinth (the CC:Tweaked jar, used to build the ROM). The docs say the first setup takes about a minute. **Never commit or publish the ROM:** its license doesn't allow this project to redistribute it. Start without caching, so the ROM isn't stored in the public repo's Actions cache |
| Minecraft | `--mc 1.21.1`, which emulates CC:Tweaked 1.121.0. Compare this with the server's version |
| Monitors | `seat1`, `seat2` and `dash`, each 3x2. Every file can use the same three |
| Time limit | `--timeout 300` for each file. **The default is 30 seconds, but three files took longer than that here** (30, 63 and 92 seconds) |
| Speed | `--timescale 4`, as in the local run. Start with `CRAFTOS_TEST_CONCURRENCY=2`, because GitHub's runners are likely to be slower than this PC. If tests fail because of timing, try 1, then a lower timescale. **Don't retry failed tests automatically**, because that could hide real bugs |
| Secrets | None for the tests. The publishing job uses GitHub's built-in token |

The test step:

```yaml
- run: npm ci
- run: npx --no-install craftos-mcp setup
- run: >-
    npx --no-install craftos-mcp test
    tests/
    --mc 1.21.1 --timescale 4 --timeout 300
    --monitor seat1:3x2 --monitor seat2:3x2 --monitor dash:3x2
    --reporter json --out test-results/results.json
  env:
    CRAFTOS_TEST_CONCURRENCY: 2
- run: python3 scripts/check_tests.py test-results/results.json
```

In `cc-casino`, `tests/` will only contain the casino tests. The test job also needs to check out the repo and set up Node.js, with both actions pinned to exact commits. Keep the results file even if a test fails, so it can be downloaded and checked.

**Don't rely only on the test command's exit code.** In 0.7.1, if a computer stops between tests, its file can be marked `failed` without adding to the failure count. The command would then exit as if everything passed. The README also warns that a file that stops early can be marked `passed`. To catch both problems, we'll write `check_tests.py`. It must check that:
- the list of test files in the results exactly matches the files in `tests/`
- every file's status is `passed`, with no failed or skipped tests
- each file's number of passing tests matches its number of `T.test(` lines. This works for all 17 files now. If a test is ever created in a loop, switch to a saved list of expected counts

**Keep testing and publishing in separate jobs:**
- **Test:** runs on pull requests and pushes to `main`, with `contents: read`. Never use `pull_request_target` to run code from a pull request.
- **Publish:** runs only for pushes to `main`, needs the test job to pass, and is the only one of the two jobs with `contents: write`. It builds from the commit that was tested and doesn't reuse files from pull requests. Run one publish at a time, so an older build can't replace a newer nightly.

Setup checks the engine against a SHA-256 file published beside it. If that file is missing, it only shows a warning. If there's no engine for 0.7.1, it uses the **latest release** instead. Setup output must therefore show neither `not verified` nor `using the latest`; otherwise, stop the job. The jar's hash is stored in the package.

**Before relying on it:** get several clean runs in a row in Actions. Then use temporary branches to check that a failing test, a file that times out and a file that stops early each block publishing.

Some tests use simulated drives because the emulator can't move floppies between a chest and a drive. Remote updates also need new tests with several computers and HTTP downloads, as described in section 6. For those, we need to find out whether the emulator can make HTTP requests in Actions, or use a simulated download. **Passing emulator tests doesn't replace testing on a real table.**

### GitHub's limits

- **Don't use the GitHub API from in-game computers.** Without a login, it allows 60 requests an hour **per IP address**, and in-game computers normally share the server's address.
- **Download bundles from GitHub Releases.** GitHub documents no bandwidth limit for them.
- **Only the bank reads `channels.json`**, every 10 minutes and when you choose **Check now**. It uses `raw.githubusercontent.com`, which limits requests without a login, but GitHub doesn't give a number. It may also return an old copy for a short time, so a new build might not show up right away. If a check fails, keep the last known result and try again later. The casino keeps running.

## 3. Remote updates

### How it works

```
GitHub ── channels.json ──> Bank ── signed check-in reply: "install build 142, SHA-256 ..." ──> table / ATM
   └────────────────────── casino.bundle (HTTPS) ──────────────────────────────────────────────────┘
```

Tables and ATMs already check in with the bank every 5 seconds (`hello`). The reply is signed with that computer's own key and matched to its request, so a reply can't be forged without the key or reused later. We only need to add some fields:

- **Request:** `build`, `startup` (the version of its startup file), installed packages, and the update's `state` and any error. States: `current`, `downloading`, `ready`, `waiting`, `restarting`, `trial`, `failed`.
- **Reply:** `update = { build, size, sha256, apply }`. With `apply = false`, the computer only downloads the build and gets it ready. With `apply = true`, it can also restart when it's safe.

Today's computers ignore fields they don't know, so old and new versions can still talk to each other. This also means we don't need new message types or a program listening for "update now" messages.

The bank keeps its update progress in `/casino_data/bank/rollout.dat`, **not in the money records**. It can then continue after restarting, and the format of the books doesn't change.

### Rules for each computer

- **Download only from the repo address built into the program.** The bank sends a build number, size and hash, but never a URL.
- **Check the size, SHA-256 and header** before saving any program files. The header must match the requested build and include every installed package. Then check every file's checksum and that its Lua compiles. Until this is done, the running program's files aren't touched.
- **Only write to program files in `casino/`.** Reject unsafe paths, and never write to `casino/config.lua`, `casino_data/` or `/startup.lua`.
- **Don't go back to an older build** unless you approve it at the bank and its data version matches (section 5).
- **Download while the game runs.** Use `http.request` and its events instead of waiting on `http.get`. If there's an error, report it, wait, and try again without stopping the game.

### When it's safe to restart

Games and ATMs already recover if they restart partway through something. Waiting keeps players from being interrupted and avoids switching versions mid-round. Each program gets a `drain()` function, which stops new activity, and a `safeToRestart()` function, which says when it's ready:

| Computer | Ready to restart when |
|---|---|
| Roulette | no round is running, no chips are waiting to be bet, and there are no late refunds left |
| Craps | it's between rolls, no new bets are waiting, and all payments have finished. **Don't wait for every bet to come down**: they can stay up indefinitely and are already saved |
| Blackjack | no hand is running, no chips are waiting to be bet, and all payments have finished |
| ATM | nothing is in progress (`busy`, `job` and the saved transaction are all clear) and staging is empty. If a player leaves their card in, wait until there have been no touches for 60 seconds. The card stays in the drive |
| Bank | you've approved it, and every online table and ATM has paused or you've chosen to continue without it |

- Every table and ATM also needs an empty outbox with no unprocessed replies. If several games share a computer, they must **all** be ready.
- Once a computer starts draining, let current play finish, block new bets and transactions, and show **"Updating. Back in a minute."** Otherwise, a busy table might never be ready. If it can't get ready, cancel the pause after a time limit and report why. Never force a restart.
- Use a separate update pause. **Don't change the table's open/closed setting**, or an update could reopen a table you closed on purpose.
- Pauses end automatically if the rollout is cancelled. If the bank goes offline, they end after a time limit. The bank needs longer than that to restart, so test its timing too.

### At the bank: the Updates page

Press **U** on the bank's console. (The current menu fills its line, so it needs a new layout.) The page shows each computer's build, target build, status and any error. It has these actions: **Check now, Update, Pause, Resume, Cancel, Retry** and **Change channel**. Cancel stops any update that hasn't started replacing files.

An approved rollout locks in one build and its hash, so it doesn't change if someone promotes another build partway through. It then runs in this order:

1. **Get ready:** every online computer that will be updated downloads and checks the build. Nobody is interrupted.
2. **Update the bank:** pause the tables and ATMs, restart the bank into the new build, wait for it to pass its health check, then end the pause.
3. **Update one table:** you choose which one. The rollout then waits for you to check it and continue.
4. **Update the rest, one at a time.** This is slower, but only one of these computers is down at a time. **Stop at the first failure.**

Computers that are offline or in unloaded chunks are marked **pending**. They get the update when they reconnect, unless the rollout was stopped or cancelled.

**The bank goes first, so each new bank build must still work with the previous stable tables and ATMs.** The bank won't send a build to a computer if that build needs a newer bank. This also covers one table on beta while the bank stays on stable: if the beta needs a newer bank, the update is blocked, with a clear reason.

Start with your approval required for every update. Once this has worked well for a while, automatic updates could be an option for **test computers only**.

## 4. Installing and recovering

### Replacing files safely

The current installer can't be used for remote updates as it is. It asks questions, waits for someone to remove the disk, and won't run while the casino is running. If it's interrupted, `main.lua` won't start until someone runs the install disk again. If the interruption happens while `main.lua` itself is being replaced, that file could even be missing.

Move the shared checking and file-replacement code into one module for floppy, web and remote installs. Then put a **small recovery program in `/startup.lua`**. It doesn't load anything from `/casino`, and **remote updates never change it**:

1. While the casino runs, save and check the new files in `/casino_update/new`.
2. Once it's safe, mark the update `ready` in `/casino_update/state.dat` and restart.
3. Before the casino starts, `/startup.lua` copies the current program files **and install record** to `/casino_update/old`, checks the copies and marks the update `swapping`. It then replaces the files, removes ones that are no longer used, updates the install record and marks the update `trial`.
4. Every step must be safe to repeat. If the power goes out or the chunk unloads, the next start picks up where it left off. The state file needs the same crash-safe saving as `Store.save`, including recovery from its `.new` file.
5. **Health check:** tables and ATMs pass once the program is running and its updater has handled a signed reply from the bank. That shows the computer can still get the next update. The bank passes after opening its books and running for 60 seconds. Once the check passes, delete the backup.

If the bank is offline, the check keeps waiting. That doesn't count as a failure.

### Undoing a bad update

If a new build fails 3 times before passing its health check, `/startup.lua` restores the old files **only if the data versions match**. Otherwise, it stops and asks for an admin.

- **Count failures, not restarts.** A chunk unloading isn't a failure. `main.lua` must record a crash before it restarts, and `/startup.lua` must record when `main.lua` can't run at all.
- **Never automatically undo an update after a `HALT:` error.** It can mean there's a problem with the money records, so an admin needs to look at it. Today's behaviour stays the same.
- **Only undo program files. Never restore old `casino_data`.** Its money records would no longer match the other computers'.
- After an undo, don't automatically try that build again. Report the failure and wait for an admin to choose **Retry**.

This catches crashes, but **not mistakes like wrong payouts**. That's why there are tests, a beta table and a pause after the first table updates.

### Installing a new computer

```
wget run https://github.com/<you>/cc-casino/releases/download/build-142/get.lua blackjack
```

This example is for build 142. The README should always show the command for the current stable build. Don't use GitHub's `releases/latest` link: "latest" might not match your stable channel.

Like today's installer, `get.lua` must **turn off disk startup before doing anything else**, and you should connect player drives only after that. Each copy of `get.lua` includes its bundle's hash. It checks the download and installs the files, then `setup` asks for the key disk as usual. To add a game to a computer that already has one, use the same build for both games. The installer should refuse a mix.

### When you'll still need to visit

- Installing a new computer, adding a package, enrolling it or changing its devices.
- Changing `/startup.lua`. These changes should be rare, and the bank should show which computers have an old one.
- Fixing a computer that's off, was stopped with Q, has a `HALT:` error, or keeps crashing and can't be undone. A computer has to be running the updater to get an update.
- Editing `config.lua`. ATM item values have to match on every ATM, so managing them from the bank would be a good separate project.

## 5. Keeping money and saved data safe

**Old code can't always read newer data.** This has already happened: after a rename in 0.6.0, an older bank might not start. Before any build can be undone:

- Give each package a **data version**. Increase it whenever the previous code couldn't safely read data written by the new code. This covers the books and log, outboxes, rounds and bets in progress, shoes, transactions and random-number state.
- A build must be able to read the previous stable build's data, including rounds in progress. Each release must say which older data versions it can read, and the updater must refuse it otherwise. Add tests that use saved data from the previous stable build.
- If data versions differ, block undo, even if an admin asks for it. Fix the problem with a newer build instead. The same rule applies when moving from nightly or beta back to an older stable build. Otherwise, wait for stable to catch up.
- Put data changes in their own release when possible, and say in its notes that it can't be undone.

**Who can release updates?** Anyone who can push code or promote builds could put code on computers that handle money. The SHA-256 check catches damaged or swapped downloads, **but it doesn't protect you if someone takes over your GitHub account**: they could change both the build and its hash. To reduce the risk:
- Use two-factor authentication, and limit who can push or run workflows.
- Protect `main`, the `channels` branch and `build-*` tags as much as your GitHub plan allows. Make sure the release workflows can still update them.
- Give workflows only the permissions they need. Pin third-party actions to exact commits, and never publish from a pull request.
- Require approval at the bank. It locks in the hash, so later changes on GitHub can't replace an approved build.

Signing builds with a key kept off GitHub would protect better against a stolen account. It would also need signature-checking code in Lua and a safe place for the key, so I'd leave it out of the first version. Keep all live bank computers on manual approval.

---

## 6. Build order

| Phase | Work | Done when | Size |
|---|---|---|---|
| **0. Check HTTP** | HTTP is on in the server. The release download check below still needs to be done before phase 3 | A computer there can download a real release file | Tiny |
| **1. Split the repo (done)** | Section 1, with no new features | Done: all 210 tests pass with only `cc-casino`'s files loaded, and a Roulette floppy install reaches setup in the emulator | Small |
| **2. Publish builds (done)** | Build numbers, the bundle, emulator tests in GitHub Actions, `check_tests.py`, channels and Promote | Clean runs pass reliably, and the three kinds of test failure above all block publishing. A push that passes updates nightly. Promoting it uses the exact same files | Medium |
| **3. Safer installs (done, not tested in game)** | Shared install code, the recovery program in `/startup.lua`, data versions and the web installer | Interrupting every write, delete and move always leads to a working old or new version, or a clear stop that needs an admin. Never a mix | Large |
| **4. Remote updates (built; in-game tests left)** | The updater, `drain()` and `safeToRestart()` for each program, the Updates page and rollouts | The tests below pass, including several remote updates in a row in a test world | Large |
| **5. Go live** | The last round of visits, then the first remote update | Every computer shows the right build, and one small remote update has worked on all of them | Small, but takes time in game |
| **6. Later, if useful** | Automatic updates for test computers, and managing ATM item values from the bank | | Optional |

**Don't install phases 1 to 4 on the live casino one at a time.** Combine them into 0.9.0 so there's only one round of visits. If you want to stop early, phases 1 to 3 already replace install floppies with a web command, but you'd still have to visit each computer.

Before building the bank's Updates page or the players' "Updating" screens, I'll send you emulator screenshots to approve.

### Phase 0 check

HTTP is on in the server, so phases 1 and 2 can start. HTTP rules can still block particular sites, and GitHub redirects release downloads to another one. **Before phase 3**, use `wget` to download our first published bundle and `channels.json` to a spare computer on the server, **not one that runs the casino**. If either fails, check that the server's rules allow `raw.githubusercontent.com`, `github.com` and the site GitHub redirects to.

### Tests needed before going live

- **Bad downloads:** GitHub down, timeouts, rate limits, incomplete files, the wrong size or hash, damaged headers, unsafe paths and a full disk. The current version should keep running each time.
- **Messages:** forged, replayed, old and damaged replies, plus old banks with new computers and new banks with old computers. A computer must never install anything without a valid signed reply.
- **Interruptions:** stop after every file operation, both while updating and while undoing. Also stop while saving the state file and install record.
- **During play:** every game phase and ATM step, craps bets left up, a forgotten card, several games on one computer, late bets, and the bank going offline while paused. Balances must add up, and nothing should be paid twice.
- **Bad builds:** code that won't compile, a crash on startup, a crash loop, a `HALT:`, and a data version that can't be undone.
- **Rollouts:** the bank restarting partway through, offline computers, a first-table failure, Cancel, and a newer promotion during a rollout.
- **Speed:** animations stay smooth while a build downloads and is checked. Use `table_bench.lua` with five seats.

### The last round of visits

1. In a test world, go from 0.8.0 to 0.9.0, then do **at least two remote updates in a row**. The second proves that the updated updater still works. Also test a failed update.
2. **Only update computers running 0.8.0 to 0.9.0.** Check each computer's version first, and follow the notes in `CHANGELOG.md` to bring any older ones up to date.
3. Close the tables, and let their rounds and payments finish. Wait for craps bets to come down too, and for ATM transactions to finish. Then stop the bank with Q, **update it first** and reboot it.
4. At each table and ATM, press Q and use the new installer once for **every package** on that computer. Let it replace `/startup.lua`, because recovery depends on the new one. If you have your own code in that file, move it somewhere else first. Reboot only after the last package.
5. At the bank, check every computer's build **and startup version**. Reopen the tables, then send a small remote update to every computer.

You won't need to enroll computers again or rerun setup. Keys, balances, bets and `config.lua` stay as they are. Make a 0.9.0 floppy for each package as a fallback too. You don't need to use them if the web installer works.

### Release notes after this

`CHANGELOG.md` should still list the changed files and affected computers. The long floppy steps can be replaced with:
- **How to update:** from the bank, or by visiting (and why)
- **Computers affected:** Bank, ATM, Roulette, Craps or Blackjack. A rollout still puts the same build on all of them
- **Can be undone:** yes or no, with each package's data version
- **Needs a newer bank:** the oldest bank build that works
- **Do by hand:** any setup, `config.lua` or `/startup.lua` changes
- **Fallback floppies:** which ones to remake

---

## Decisions for you

| Question | My recommendation |
|---|---|
| Can the casino's source be public? | **Decided: yes**, as `cc-casino` |
| Should emulator tests run in GitHub Actions? | **Decided: yes.** They have to pass before a build is published |
| How many channels? | **All three.** With pointers, the third adds almost no work. Only use nightly with a separate test bank |
| Should updates install automatically? | **No, approve them at the bank.** Consider automatic updates later, for test computers only |
| Keep install floppies? | **Yes, as a fallback** |
| Which table should update first? | Your quietest table. You'll choose it in each rollout |

**Next step:** the phase 0 download check, then a test world (see "Still to do" at the top).

## Sources

- **This project:** `install.lua`, `main.lua`, `manifest.lua`, `lib/net.lua`, `lib/store.lua`, the bank server, console and ledger, the table and ATM programs, `FILES.md` and `CHANGELOG.md`. I also ran all 210 tests, measured bundle size and hashing speed, and ran the version comparison, in the emulator.
- **Emulator:** the installed `craftos-mcp` 0.7.1 README (including its CI section), setup scripts, test command and test runner code, plus the system libraries its engine needs.
- **GitHub:** [API limits](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api), [releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases) and [limits on downloads without a login](https://github.blog/changelog/2025-05-08-updated-rate-limits-for-unauthenticated-requests/).
- **CC:Tweaked:** [HTTP](https://tweaked.cc/module/http.html), [local addresses and example limits](https://tweaked.cc/guide/local_ips.html), and the source for its [default address rules](https://raw.githubusercontent.com/cc-tweaked/CC-Tweaked/mc-1.21.x/projects/common/src/main/java/dan200/computercraft/shared/config/AddressRuleConfig.java) and [storage limits](https://raw.githubusercontent.com/cc-tweaked/CC-Tweaked/mc-1.21.x/projects/common/src/main/java/dan200/computercraft/shared/config/ConfigSpec.java).
