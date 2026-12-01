# cc-casino

A casino for CC:Tweaked: one bank computer, ATMs, and shared game tables on advanced monitors. The bank, ATM, roulette, craps, blackjack and slot machines are all built. The bank can also show a read-only dashboard on an advanced monitor (press **D** on its console). Put it where only admins can see it.

- **[casino/FILES.md](casino/FILES.md)** lists the files and blocks each computer needs, and how to make install floppies.
- **[casino/slots/README.md](casino/slots/README.md)** explains how to add a slot machine.
- **[casino/CHANGELOG.md](casino/CHANGELOG.md)** lists what to update on which computers.

**How it fits together:** the bank holds every balance. ATMs and tables talk to it with signed rednet messages, and each has its own key. A player card is an ordinary floppy, recognized only by its disk ID, so copying its files gains nothing. There's no PIN: whoever holds a card can spend it. If a card is lost, freeze it at the bank, then move its balance to a new one.

**Getting started:**
1. Install the bank (`disk/install`) in a locked, chunk-loaded room.
2. Install an ATM. At the bank, choose **cOmputers > Enroll a computer**, then put a blank floppy in a drive on the bank to copy the key. Put that floppy in a drive on the ATM when its setup asks for it. Setup erases the key once it works. (You can also type in the bank ID and key.)
3. Check the item values in the ATM's `/casino/config.lua`, and keep them the same on every ATM. By default, ATMs only take diamonds, worth 100 credits each, so cash-outs are in multiples of 100. You can add more items, but then **players can deposit one item and cash out another at these rates**, so set them with your farms in mind.
4. Fund the house, or tables will refuse every bet: deposit at the ATM, then at the bank choose **Cards > your card > Move credits to the house**.

5. Install a roulette, craps or blackjack table or a slot machine, enroll it as a **Table**, and follow its setup. Change its bet limits or rename it at the bank under **Tables**.

**Security:** lock up (or claim) every computer, modem, cable, staging chest, vault and card chest. Players should reach only monitors, card drives and the ATM tray. Run `disk/install` or `setup` **before** connecting any drive players can use. Until then, a floppy's startup file could run on reboot and steal that computer's key. Messages can't be forged, but they aren't encrypted. **Keep key disks safe until setup erases them**, and only use them in drives players can't reach.

**If something stops:** everything carries on after a restart. If a screen says an admin is needed, the books didn't add up or a file is damaged, so the program stopped instead of guessing. Don't delete files in `/casino_data`.

**Repo status:** this is **1.0.2**. It has craps, blackjack and roulette fixes for 1.0.0, the first full release. **Only install a build on a live casino once it's promoted to stable.** To upgrade, follow **[casino/UPGRADE_1.0.0.md](casino/UPGRADE_1.0.0.md)**. The exact 0.8.0 source is this repo's first commit. **[casino/DEPLOYMENT_PLAN.md](casino/DEPLOYMENT_PLAN.md)** explains how releases were designed.

**Builds:** every push to `main` that passes all the tests becomes a numbered [release](../../releases), and **nightly** points to it. To point **beta** or **stable** to a build, run the **Promote** workflow with its number. It never rebuilds anything, and refuses a build whose bundle has changed since it was published. The [`channels`](../../tree/channels) branch lists the build each channel uses. **Only use nightly in a test world with its own bank and keys.** Don't delete and recreate the Build workflow: its run number is the build number, so it would start again from 1.

**Web installer:** each release has its own `get.lua`. For build 142 and a blackjack table, run `wget run https://github.com/CrispyBacon1999/cc-casino/releases/download/build-142/get.lua blackjack`. It only installs that exact build, and checks its SHA-256 first. For the current stable build, use the `build` number under `stable` in [channels.json](https://raw.githubusercontent.com/CrispyBacon1999/cc-casino/channels/channels.json).

**Building by hand:** `python3 sim/casino/make_bundle.py` makes `dist/casino-setup.lua`, for making install floppies. It's always build 0. `dist/` isn't kept in the repo.

**Tests:** run `npm ci`, then use the **Run every test** command in [.github/workflows/build.yml](.github/workflows/build.yml) (make a `test-results` folder first). Then run `python3 scripts/check_tests.py test-results/results.json`. It checks that every test ran, because a file that stops early or skips tests can still look as if it passed. `scripts/try_bad_tests.py` checks that the checker catches bad runs, and `scripts/check_bundle.sh` checks a new bundle with the casino's own Lua code. `casino_play.test.lua`, `casino_craps_play.test.lua` and `casino_blackjack_play.test.lua` need monitors `seat1` and `seat2` (3x2 blocks), and `timeScale: 4` makes it faster. `casino_keydisk.test.lua` and `casino_cards.test.lua` use simulated drives, because the emulator can't move floppies between a chest and a drive. `casino_atm_update.test.lua` needs monitor `seat1`. `casino_dashboard.test.lua` needs monitor `dash` (3x2 blocks). `casino_slots_play.test.lua` needs monitors `slot` (1x2 blocks) and `seat1`. `sim/casino/slots_odds.lua` shows what each slot machine pays back (it needs LuaJIT, and runs outside the game). `sim/casino/table_bench.lua` is the five-seat speed test, `slots_bench.lua` is the same for four slot machines, and `sim/casino/roulette_design.lua`, `craps_design.lua`, `blackjack_design.lua`, `dashboard_design.lua`, `slots_design.lua`, `atm_design.lua` (free cards) and `update_design.lua` (remote updates) show the screens with sample data. `python3 sim/casino/make_worlds.py` makes empty emulated computers with install floppies. `python3 sim/casino/make_update_worlds.py` makes a bank, an ATM and two tables, plus good and broken builds, for trying remote updates. Only the download is simulated. `table_bench.lua` has an `update` mode, which prepares builds over and over while five players play.
