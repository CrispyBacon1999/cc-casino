# cc-casino

A casino for CC:Tweaked: one bank computer, ATMs, and shared game tables on advanced monitors. The bank, ATM, roulette, craps and blackjack are all ready. The bank can also show a read-only dashboard on an advanced monitor (press **D** on its console). Put it where only admins can see it.

- **[casino/FILES.md](casino/FILES.md)** lists the files and blocks each computer needs, and how to make install floppies.
- **[casino/CHANGELOG.md](casino/CHANGELOG.md)** lists what to update on which computers.

**How it fits together:** the bank holds every balance. ATMs and tables talk to it with signed rednet messages, and each has its own key. A player card is an ordinary floppy, recognized only by its disk ID, so copying its files gains nothing. There's no PIN: whoever holds a card can spend it. If a card is lost, freeze it at the bank, then move its balance to a new one.

**Getting started:**
1. Install the bank (`disk/install`) in a locked, chunk-loaded room.
2. Install an ATM. At the bank, choose **cOmputers > Enroll a computer**, then put a blank floppy in a drive on the bank to copy the key. Put that floppy in a drive on the ATM when its setup asks for it. Setup erases the key once it works. (You can also type in the bank ID and key.)
3. Check the item values in the ATM's `/casino/config.lua`. **Players can deposit one item and cash out another at these rates**, so set them with your farms in mind.
4. Fund the house, or tables will refuse every bet: deposit at the ATM, then at the bank choose **Cards > your card > Move credits to the house**.

5. Install a roulette, craps or blackjack table, enroll it as a **Table**, and follow its setup. Change its bet limits or rename it at the bank under **Tables**.

**Security:** lock up (or claim) every computer, modem, cable, staging chest, vault and card chest. Players should reach only monitors, card drives and the ATM tray. Run `disk/install` or `setup` **before** connecting any drive players can use. Until then, a floppy's startup file could run on reboot and steal that computer's key. Messages can't be forged, but they aren't encrypted. **Keep key disks safe until setup erases them**, and only use them in drives players can't reach.

**If something stops:** everything carries on after a restart. If a screen says an admin is needed, the books didn't add up or a file is damaged, so the program stopped instead of guessing. Don't delete files in `/casino_data`.

**Repo status:** the casino moved here from `cc-reactor`. The latest finished version is **0.8.0**. The code here is **0.9.0, which is still in development, so don't install it yet**. The exact 0.8.0 source is this repo's first commit. **[casino/DEPLOYMENT_PLAN.md](casino/DEPLOYMENT_PLAN.md)** explains what's next.

**Building:** `python3 sim/casino/make_bundle.py` makes `dist/casino-setup.lua`. `dist/` isn't kept in the repo.

**Tests:** run `tests/casino_*.test.lua` with craftos-mcp, and check that each file reports as many passes as it has `T.test(` lines. A file that stops early is still marked "passed". `casino_play.test.lua`, `casino_craps_play.test.lua` and `casino_blackjack_play.test.lua` need monitors `seat1` and `seat2` (3x2 blocks), and `timeScale: 4` makes it faster. `casino_keydisk.test.lua` and `casino_cards.test.lua` use simulated drives, because the emulator can't move floppies between a chest and a drive. `casino_dashboard.test.lua` needs monitor `dash` (3x2 blocks). `sim/casino/table_bench.lua` is the five-seat speed test, and `sim/casino/roulette_design.lua`, `craps_design.lua`, `blackjack_design.lua`, `dashboard_design.lua` and `atm_design.lua` (free cards) show the screens with sample data. `python3 sim/casino/make_worlds.py` makes empty emulated computers with install floppies.
