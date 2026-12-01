# Which files go on each computer

Each list is complete: a computer needs every file in its own section and nothing from the others. The easiest way to install them is with a floppy made by `mkdisk` (see the end of this file).

**Ready now:** all six packages: Bank, ATM, Roulette, Craps, Blackjack and Slots. Each game's section is added when that game is finished.

Every computer also needs `/startup.lua`, a copy of `/casino/startup.lua`. It starts the casino, and finishes or undoes updates. The installer makes this copy; if you copy files by hand, make it yourself.

**Files marked "created here" belong to that one computer. Don't copy them to another computer.** They hold its key, its money records or your settings. To back up a computer, stop the casino first, then copy all of `/casino_data/`. Never restore an old backup of one computer while the others carry on: its money records would no longer match theirs.

**Update a computer with an install disk or the web installer.** They work together, so you can switch between them. The casino won't start if its version or build doesn't match its install record. If you copied the files by hand, copy every changed file by hand. Remote updates won't work on that computer until you use an installer.

## Bank: `bank`

One computer in a locked room that stays chunk-loaded. **Needs:** an ender modem (or a wireless modem in range of everything).

**Optional:** a disk drive for key disks, where players can't reach it. Put in a blank floppy after you enroll a computer, and the bank can write that computer's key to it. For a computer that's already enrolled, press **O** and choose **Copy a computer's key to a floppy**.

**Optional:** a dashboard on an advanced monitor, at least 3x2, touching the computer or on a wired network. It shows house funds, so **put it where only admins can see it**. It's read-only: touching it only changes the page. It never shows players' names, cards or balances. Press **D** on the bank's console to choose the monitor, change it or turn it off.

**Updates:** press **U** on the bank's console. `CHANGELOG.md` has the steps. The server must allow HTTP to `github.com`, `raw.githubusercontent.com` and `release-assets.githubusercontent.com`.

**Renaming:** for a table, press **T** on the bank's console, choose it, then **Rename**. For a computer, press **O**, then choose **Rename a computer**. Both can keep running. Bets, settings, profit and keys are kept.

Files to install:

- `/casino/bank/console.lua`
- `/casino/bank/dashboard.lua`
- `/casino/bank/ledger.lua`
- `/casino/bank/rollout.lua`
- `/casino/bank/server.lua`
- `/casino/bank/updates.lua`
- `/casino/build.lua`
- `/casino/config.default.lua`
- `/casino/lib/bundle.lua`
- `/casino/lib/conf.lua`
- `/casino/lib/devices.lua`
- `/casino/lib/installer.lua`
- `/casino/lib/keydisk.lua`
- `/casino/lib/net.lua`
- `/casino/lib/pix.lua`
- `/casino/lib/prompt.lua`
- `/casino/lib/rng.lua`
- `/casino/lib/sched.lua`
- `/casino/lib/sha256.lua`
- `/casino/lib/store.lua`
- `/casino/lib/ui.lua`
- `/casino/lib/updater.lua`
- `/casino/main.lua`
- `/casino/setup.lua`
- `/casino/startup.lua`
- `/casino/table/widgets.lua`
- `/casino/version.lua`

Files created here:

- `/casino/config.lua` (created here) your settings (the bank has none that matter yet)
- `/casino_data/node.dat` (created here) this computer's role
- `/casino_data/installed.dat` (created here) which packages and build are installed
- `/casino_update/` (created here) an update in progress, with its backup. Don't edit or delete it
- `/casino_data/bank/` (created here) **all balances and keys**: `books.dat`, `books.log`, `rng.dat` and the readable `audit.log`
- `/casino_data/bank/rollout.dat` (created here) the update channel and the rollout in progress
- `/casino_data/bank/screen.dat` (created here) which monitor shows the dashboard
- `/casino_data/crash.txt` (created here) the latest error, if there was one

Set this one up first. `setup` shows its computer ID.

## ATM: `atm`

**Needs:** an ender modem on the computer, and a wired network (wired modems and cable; right-click each modem to turn it on) with:
- an advanced monitor, at least 2x2
- a disk drive for player cards
- the **tray**, an inventory players can open
- the **staging** inventory, locked away and empty
- the **vault** inventory, locked away, which holds the items for cash-outs
- optional, for free cards: a locked **card chest** of new, blank floppies. For this, the drive must also be on the wired network and not touching the computer. Setup tests it by moving a floppy to the drive and back. To add it later, run `casino/setup`, keep the devices and choose **Set up free cards**.

The inventories must be on the wired network and **not touching the computer**. Connect the player drive only after `disk/install` or `setup` has started, because that's what turns off disk startup.

Files to install:

- `/casino/atm/cards.lua`
- `/casino/atm/cashier.lua`
- `/casino/atm/setup.lua`
- `/casino/atm/ui.lua`
- `/casino/build.lua`
- `/casino/config.default.lua`
- `/casino/lib/bundle.lua`
- `/casino/lib/card.lua`
- `/casino/lib/conf.lua`
- `/casino/lib/devices.lua`
- `/casino/lib/installer.lua`
- `/casino/lib/keydisk.lua`
- `/casino/lib/net.lua`
- `/casino/lib/pix.lua`
- `/casino/lib/prompt.lua`
- `/casino/lib/rng.lua`
- `/casino/lib/sched.lua`
- `/casino/lib/sha256.lua`
- `/casino/lib/store.lua`
- `/casino/lib/ui.lua`
- `/casino/lib/updater.lua`
- `/casino/main.lua`
- `/casino/setup.lua`
- `/casino/startup.lua`
- `/casino/version.lua`

Files created here:

- `/casino/config.lua` (created here) **item values**. Keep them the same on every ATM.
- `/casino_data/node.dat` (created here) **this computer's secret key** and its devices
- `/casino_data/key.dat` (created here) **this computer's secret key**, only until setup is finished
- `/casino_data/installed.dat` (created here) which packages and build are installed
- `/casino_update/` (created here) an update in progress, with its backup. Don't edit or delete it
- `/casino_data/outbox.dat` (created here) money requests waiting for the bank
- `/casino_data/atm.dat` (created here) the transaction in progress
- `/casino_data/crash.txt` (created here) the latest error, if there was one

Setup: at the bank, choose **cOmputers > Enroll a computer**, then use a key disk in the ATM's `setup`, or type in the bank ID and key.

## Roulette table: `roulette`

One computer per table (or for several small tables). **Needs:** an ender modem on the computer, and a wired network (right-click each wired modem to turn it on) with:
- for each seat (1 to 8): an advanced monitor, at least 3x2, and a disk drive for that player's card
- optional: a shared display, an advanced monitor at least 4x3. Without one, the wheel appears on the seat monitors.
- optional: one speaker per table, on the wired network or touching the computer. The table works without it.

Bigger monitors show the same screens with larger text. Connect the player drives only after `disk/install` or `setup` has started, because that's what turns off disk startup.

Files to install:

- `/casino/build.lua`
- `/casino/config.default.lua`
- `/casino/games/roulette.lua`
- `/casino/lib/bundle.lua`
- `/casino/lib/card.lua`
- `/casino/lib/conf.lua`
- `/casino/lib/devices.lua`
- `/casino/lib/installer.lua`
- `/casino/lib/keydisk.lua`
- `/casino/lib/net.lua`
- `/casino/lib/pix.lua`
- `/casino/lib/prompt.lua`
- `/casino/lib/rng.lua`
- `/casino/lib/sched.lua`
- `/casino/lib/sha256.lua`
- `/casino/lib/store.lua`
- `/casino/lib/ui.lua`
- `/casino/lib/updater.lua`
- `/casino/main.lua`
- `/casino/play/roulette.lua`
- `/casino/setup.lua`
- `/casino/sounds/roulette.lua`
- `/casino/startup.lua`
- `/casino/table/anim.lua`
- `/casino/table/client.lua`
- `/casino/table/runtime.lua`
- `/casino/table/setup.lua`
- `/casino/table/sound.lua`
- `/casino/table/widgets.lua`
- `/casino/themes/roulette.lua`
- `/casino/version.lua`
- `/casino/views/roulette.lua`

Files created here:

- `/casino/config.lua` (created here) chip values, betting time and which sounds play
- `/casino_data/node.dat` (created here) **this computer's secret key**, its tables and their devices
- `/casino_data/key.dat` (created here) **this computer's secret key**, only until setup is finished
- `/casino_data/installed.dat` (created here) which packages and build are installed
- `/casino_update/` (created here) an update in progress, with its backup. Don't edit or delete it
- `/casino_data/outbox.dat` (created here) money requests waiting for the bank
- `/casino_data/table_1.dat` and so on (created here) each table's round in progress and recent results
- `/casino_data/rng.dat` (created here) **this computer's secret random seed**
- `/casino_data/crash.txt` (created here) the latest error, if there was one

Setup: at the bank, choose **cOmputers > Enroll a computer** and pick **Table**, then use a key disk in the table's `setup`, or type in the bank ID and key. For each seat, touch its monitor, then put a floppy in its drive. Run `casino/setup` again to add, change or remove tables. Bet limits, open/closed, volume, mute and reduced motion are at the bank under **Tables**. The house needs funds before any bet is accepted.

## Craps table: `craps`

One computer per table (or for several small tables; roulette and craps can share a computer if both packages are the same version). **It needs the same blocks as a roulette table:** an ender modem, and a wired network with a 3x2 or larger advanced monitor and a disk drive for each of 1 to 8 seats. A shared display (4x3 or larger) and one speaker per table are optional. Connect the player drives only after `disk/install` or `setup` has started.

Files to install:

- `/casino/build.lua`
- `/casino/config.default.lua`
- `/casino/games/craps.lua`
- `/casino/lib/bundle.lua`
- `/casino/lib/card.lua`
- `/casino/lib/conf.lua`
- `/casino/lib/devices.lua`
- `/casino/lib/installer.lua`
- `/casino/lib/keydisk.lua`
- `/casino/lib/net.lua`
- `/casino/lib/pix.lua`
- `/casino/lib/prompt.lua`
- `/casino/lib/rng.lua`
- `/casino/lib/sched.lua`
- `/casino/lib/sha256.lua`
- `/casino/lib/store.lua`
- `/casino/lib/ui.lua`
- `/casino/lib/updater.lua`
- `/casino/main.lua`
- `/casino/play/craps.lua`
- `/casino/setup.lua`
- `/casino/sounds/craps.lua`
- `/casino/startup.lua`
- `/casino/table/anim.lua`
- `/casino/table/book.lua`
- `/casino/table/client.lua`
- `/casino/table/runtime.lua`
- `/casino/table/setup.lua`
- `/casino/table/sound.lua`
- `/casino/table/widgets.lua`
- `/casino/themes/craps.lua`
- `/casino/version.lua`
- `/casino/views/craps.lua`

Files created here:

- `/casino/config.lua` (created here) chip values, betting time and which sounds play
- `/casino_data/node.dat` (created here) **this computer's secret key**, its tables and their devices
- `/casino_data/key.dat` (created here) **this computer's secret key**, only until setup is finished
- `/casino_data/installed.dat` (created here) which packages and build are installed
- `/casino_update/` (created here) an update in progress, with its backup. Don't edit or delete it
- `/casino_data/outbox.dat` (created here) money requests waiting for the bank
- `/casino_data/table_1.dat` and so on (created here) each table's point, **every player's bets that are still up**, and the roll in progress
- `/casino_data/rng.dat` (created here) **this computer's secret random seed**
- `/casino_data/crash.txt` (created here) the latest error, if there was one

Setup is the same as for roulette: enroll it at the bank as a **Table**, then follow its `setup`. **Keep its chunk loaded**: when a card leaves, bets that aren't locked go back to it, but locked ones stay up, and the dice only roll while the computer is running. To change or remove a table, first close it at the bank (**Tables**) and wait until no bets are up. The table computer's screen shows how many players still have bets up.

## Blackjack table: `blackjack`

One computer per table (or for several small tables; all three games can share a computer if their packages are the same version). **Needs:** an ender modem, and a wired network with a 3x2 or larger advanced monitor and a disk drive for each of **1 to 5** seats. A shared display (4x3 or larger) and one speaker per table are optional. Connect the player drives only after `disk/install` or `setup` has started.

Files to install (`book.lua` is also in the Craps package, and both games can share it):

- `/casino/build.lua`
- `/casino/config.default.lua`
- `/casino/games/blackjack.lua`
- `/casino/lib/bundle.lua`
- `/casino/lib/card.lua`
- `/casino/lib/conf.lua`
- `/casino/lib/devices.lua`
- `/casino/lib/installer.lua`
- `/casino/lib/keydisk.lua`
- `/casino/lib/net.lua`
- `/casino/lib/pix.lua`
- `/casino/lib/prompt.lua`
- `/casino/lib/rng.lua`
- `/casino/lib/sched.lua`
- `/casino/lib/sha256.lua`
- `/casino/lib/store.lua`
- `/casino/lib/ui.lua`
- `/casino/lib/updater.lua`
- `/casino/main.lua`
- `/casino/play/blackjack.lua`
- `/casino/setup.lua`
- `/casino/sounds/blackjack.lua`
- `/casino/startup.lua`
- `/casino/table/anim.lua`
- `/casino/table/book.lua`
- `/casino/table/client.lua`
- `/casino/table/hands.lua`
- `/casino/table/runtime.lua`
- `/casino/table/setup.lua`
- `/casino/table/sound.lua`
- `/casino/table/widgets.lua`
- `/casino/themes/blackjack.lua`
- `/casino/version.lua`
- `/casino/views/blackjack.lua`

Files created here:

- `/casino/config.lua` (created here) chip values, betting time and which sounds play
- `/casino_data/node.dat` (created here) **this computer's secret key**, its tables and their devices
- `/casino_data/key.dat` (created here) **this computer's secret key**, only until setup is finished
- `/casino_data/installed.dat` (created here) which packages and build are installed
- `/casino_update/` (created here) an update in progress, with its backup. Don't edit or delete it
- `/casino_data/outbox.dat` (created here) money requests waiting for the bank
- `/casino_data/table_1.dat` and so on (created here) each table's **shoe (the order of every card left)** and the hand in progress
- `/casino_data/rng.dat` (created here) **this computer's secret random seed**
- `/casino_data/crash.txt` (created here) the latest error, if there was one

Setup is the same as for roulette: enroll it at the bank as a **Table**, then follow its `setup`. **Lock this computer away:** anyone who can read its files can see which cards come next. If its chunk unloads during a hand, the same cards and turn come back when it loads again.

## Slot machines: `slots`

One computer for one machine, or for several. **Needs:** an ender modem on the computer. Everything else connects through a wired network (right-click each wired modem to turn it on), or by touching the computer. For each machine:
- an advanced monitor, **1 wide and 2 tall** or larger. Bigger ones show the same screen with larger text.
- a disk drive for player cards, where players can reach it, such as under, beside or in front of the monitor
- optional: its own speaker. The machine works without it.

Players should only be able to reach the monitor and the drive. Connect the player drives only after `disk/install` or `setup` has started, because that's what turns off disk startup. Slots can share a computer with other games if their packages are the same version.

Files to install:

- `/casino/build.lua`
- `/casino/config.default.lua`
- `/casino/games/slots.lua`
- `/casino/lib/bundle.lua`
- `/casino/lib/card.lua`
- `/casino/lib/conf.lua`
- `/casino/lib/devices.lua`
- `/casino/lib/installer.lua`
- `/casino/lib/keydisk.lua`
- `/casino/lib/net.lua`
- `/casino/lib/pix.lua`
- `/casino/lib/prompt.lua`
- `/casino/lib/rng.lua`
- `/casino/lib/sched.lua`
- `/casino/lib/sha256.lua`
- `/casino/lib/store.lua`
- `/casino/lib/ui.lua`
- `/casino/lib/updater.lua`
- `/casino/main.lua`
- `/casino/play/slots.lua`
- `/casino/setup.lua`
- `/casino/slots/features.lua`
- `/casino/slots/machines/cherry.lua`
- `/casino/slots/machines/plains.lua`
- `/casino/slots/machines/sevens.lua`
- `/casino/slots/machines/thunder.lua`
- `/casino/sounds/slots.lua`
- `/casino/startup.lua`
- `/casino/table/anim.lua`
- `/casino/table/client.lua`
- `/casino/table/runtime.lua`
- `/casino/table/setup.lua`
- `/casino/table/sound.lua`
- `/casino/table/widgets.lua`
- `/casino/themes/slots.lua`
- `/casino/version.lua`
- `/casino/views/slots.lua`

Files created here:

- `/casino/config.lua` (created here) which sounds play, and how long to wait for the bank. Slots don't use chip values or betting time.
- `/casino_data/node.dat` (created here) **this computer's secret key**, its machines and their devices
- `/casino_data/key.dat` (created here) **this computer's secret key**, only until setup is finished
- `/casino_data/installed.dat` (created here) which packages and build are installed
- `/casino_update/` (created here) an update in progress, with its backup. Don't edit or delete it
- `/casino_data/outbox.dat` (created here) money requests waiting for the bank
- `/casino_data/table_1.dat` and so on (created here) each machine's spin in progress, **with its whole result, bonuses included**
- `/casino_data/rng.dat` (created here) **this computer's secret random seed**
- `/casino_data/crash.txt` (created here) the latest error, if there was one

Setup: enroll it at the bank as a **Table**, then follow its `setup`. Add each machine as its own table: choose which machine it is, touch its monitor, put a floppy in its drive, then choose its speaker. To change which machine it is later, close it at the bank, let any spin finish, then run `casino/setup` again. If it has nothing left to finish, pick it and choose **Change which machine it is**.

Bet limits are at the bank under **Tables**, and must allow at least one of that machine's bets. The smallest are 1 for Cherry Row, 5 for Neon Sevens, and 10 for Thunder Peak and Open Plains.

**The bank sets aside the biggest possible win before each spin.** The house needs this much free for each credit bet: 199 for Cherry Row, 249 for Neon Sevens, and 499 for Thunder Peak and Open Plains. If it doesn't have enough, the bet is refused and nothing is taken. Lower a machine's maximum bet if that happens often.

## Disk-making computer: `maker`

**Fastest way:** drag `dist/casino-setup.lua` from your PC onto the computer's open screen while it shows the `>` prompt, then run `casino-setup`. It unpacks everything below and helps you make all six disks. It needs an advanced or normal computer with nothing else on it, a disk drive and six blank floppies. After any casino change, rebuild it on your PC with `python3 sim/casino/make_bundle.py`. To update the disk-making computer, drag the new one in and run it again.

Any computer with a disk drive, but not one that runs the casino. It needs these files **plus every file listed above for each package you want to make**:

- `/casino/archive.lua`
- `/casino/install.lua`
- `/casino/manifest.lua`
- `/casino/mkdisk.lua`

To make a disk, put in a floppy and run one of these:

```
casino/mkdisk bank
casino/mkdisk atm
casino/mkdisk roulette
casino/mkdisk craps
casino/mkdisk blackjack
casino/mkdisk slots
```

To install on a new computer, connect only your own disk drive, put in the install disk and run `disk/install`. (If that computer has other drives with disks in them, the path may be `disk2/install` instead.) The same disk works on any number of computers, and running a newer disk updates a computer without changing the files marked "created here". Stop the casino first: press Q on its keyboard.

## Never needed in game

`tests/`, `sim/`, `scripts/`, `.github/`, `package.json`, `package-lock.json`, `casino/FILES.md`, `casino/CHANGELOG.md`, `casino/UPGRADE_1.0.0.md` and `casino/slots/README.md` are only for development and reference.
