# Casino changes (newest first)

Each entry lists the files that changed, the computers that need them, and the install disks to remake. If a computer has missed several updates, its newest install disk includes all of them.

## 1.0.2: Blackjack and roulette wait for everyone to bet

| File (path on the computer) | Change | Computers to update | Install disks to remake |
|---|---|---|---|
| `/casino/play/blackjack.lua` | changed (DEAL waits for seated players who haven't bet) | Blackjack tables | Blackjack |
| `/casino/play/roulette.lua` | changed (READY waits for seated players who haven't bet) | Roulette tables | Roulette |
| `/casino/table/runtime.lua` | changed (checks whether a seated player can still bet) | every table | Roulette, Craps, Blackjack, Slots |
| `/casino/version.lua`, `/casino/build.lua` | changed (new version and build numbers) | Bank, every ATM and table, so their builds match | all six |

No files were added or removed. Only blackjack and roulette play differently since 1.0.1. Craps and slots share the changed `runtime.lua`, but don't use the new check.

- **What changed:** pressing **DEAL** (blackjack) or **READY** (roulette) used to close betting as soon as everyone **with a bet** was ready. Anyone still choosing a bet was locked out until the next round. Now betting closes once every seated player who can bet has bet and pressed the button, or when the betting timer runs out (`bettingTime`, 30 seconds by default, from the first bet).
- **Who it doesn't wait for:** empty seats, cards that are blocked, not activated or below the table minimum, and seats whose monitor is missing or too small. Roulette also doesn't wait for a card whose late bet is still being refunded. Before an update, it only waits for players who have already bet.
- **If someone sits out with their card in:** the round starts when the timer runs out. If they eject their card, it stops waiting for them.
- **To update:** use the Bank's Updates page once this build is on your channel. **Order:** the Bank, then one table you check (a Blackjack or Roulette table if you can), then the rest. They restart by themselves. If you use the installer instead, update the Bank first, then every other computer, and reboot each one. If you skipped 1.0.1, read its notes too, because it changes craps. From 0.9.0 or older, also follow the 1.0.0 notes and [UPGRADE_1.0.0.md](UPGRADE_1.0.0.md).
- **Can be undone:** the same as 1.0.0. Saved data hasn't changed, so its versions are still 1.
- **Needs a newer bank:** no (`minBank` is 0).
- **Setup and by hand:** from 1.0.0 or 1.0.1, nothing. Don't run setup again, and leave `config.lua` and `/startup.lua` alone.
- **Disk-making computer:** only if you use floppies. Run `casino-setup.lua` from the **1.0.2 build's release**, then remake all six disks: Bank, ATM, Roulette, Craps, Blackjack and Slots. Don't use one you built yourself: it's build 0.

## 1.0.1: Craps bets go back to the card when it's ejected

| File (path on the computer) | Change | Computers to update | Install disks to remake |
|---|---|---|---|
| `/casino/play/craps.lua` | changed (returns bets that aren't locked when their card leaves) | Craps tables | Craps |
| `/casino/views/craps.lua` | changed (one new line on the help screen) | Craps tables | Craps |
| `/casino/version.lua`, `/casino/build.lua` | changed (new version and build numbers) | Bank, every ATM and table, so their builds match | all six |

No files were added or removed. Only craps plays differently.

- **What changed:** when a card leaves a craps table, every bet that **TAKE DOWN** could return goes back to it: place, hardway, don't, odds and one-roll bets, and Come bets that haven't moved to a number yet. Before, they all stayed up. This includes cards taken out by hand or moved to another seat.
- **Locked bets still stay up:** Pass bets once there's a point, and Come bets that have moved to a number. They still pay the card, even if it's gone. Returning them would let players keep the best part of the bet, then leave for free when the odds turn against them.
- **When they go back:** straight away during betting. If the card leaves once betting has closed, that roll still counts and the bets go back before the next one. If the Bank is offline, they go back when it's online again. If a drive disconnects, its card doesn't count as ejected. While any of the table's drives are missing, nothing is returned automatically.
- **When a Craps table first starts on 1.0.1**, players who have already left get their bets that aren't locked back. You don't need to do anything.
- **To update:** use the Bank's Updates page once this build is on your channel. **Order:** the Bank, then one table you check (a Craps table if you can), then the rest. They restart by themselves. If you use the installer instead, update the Bank first, then every other computer, and reboot each one. From 0.9.0 or older, also follow the 1.0.0 notes and [UPGRADE_1.0.0.md](UPGRADE_1.0.0.md).
- **Can be undone:** the same as 1.0.0. Saved data hasn't changed, so its versions are still 1.
- **Needs a newer bank:** no (`minBank` is 0).
- **Setup and by hand:** from 1.0.0, nothing. Don't run setup again, and leave `config.lua` and `/startup.lua` alone.
- **Disk-making computer:** only if you use floppies. Run `casino-setup.lua` from the **1.0.1 build's release**, then remake all six disks: Bank, ATM, Roulette, Craps, Blackjack and Slots. Don't use one you built yourself: it's build 0.

## 1.0.0: Slot machines, and the first full release

This is what changed since 0.9.0 (build 8). Use the build promoted to **stable**, and check that the Bank shows it as 1.0.0. Steps for both upgrades are in [UPGRADE_1.0.0.md](UPGRADE_1.0.0.md).

| File (path on the computer) | Change | Computers to update | Install disks to remake |
|---|---|---|---|
| `/casino/version.lua`, `/casino/build.lua` | changed (new version and build numbers) | Bank, every ATM and table | all six |
| `/casino/table/runtime.lua` | changed (lets each slot machine have its own colors and sounds) | every table | Roulette, Craps, Blackjack, Slots |
| `/casino/table/setup.lua` | changed (adds slot machines; other games' setup is the same) | every table | Roulette, Craps, Blackjack, Slots |
| `/casino/games/slots.lua`, `/casino/play/slots.lua`, `/casino/views/slots.lua`, `/casino/themes/slots.lua`, `/casino/sounds/slots.lua` | **added** (slot machines) | new Slots computers, and any table computer you add slots to | Slots (**new**) |
| `/casino/slots/features.lua` | **added** (bonuses the machines share) | same | Slots |
| `/casino/slots/machines/cherry.lua`, `plains.lua`, `sevens.lua` and `thunder.lua` | **added** (Cherry Row, Open Plains, Neon Sevens and Thunder Peak) | same | Slots |
| `/casino/manifest.lua` | changed (adds the Slots package) | disk-making computer | none |

No files were removed. Remote updates and the installers give every computer the same build, even if only its version and build numbers changed.

- **From 0.9.0 (build 8, 10 or 12):** update from the Bank. You don't need to visit computers that can be updated remotely. If the Bank says one **needs a visit**, use the installer there. **Order:** the Bank, then one table you check, then the rest. They all restart by themselves. If build 10 or 12 is installed, its slots update the same way.
- **From 0.8.0 or older:** visit every computer, starting with the Bank, and reboot each one. Use the 0.9.0 notes too: its new `/startup.lua` and payment settings apply to you. First bring any computer older than 0.8.0 up to 0.8.0.
- **Can be undone:** from 0.9.0, a remote update can be undone if it crashes 3 times before its health check. After that it can't, and floppy and web installs never can. Saved data versions are still 1 for every package, so they don't block it. **You can't go back to 0.8.0 with the installer.**
- **Needs a newer bank:** no (`minBank` is 0). The Bank still updates first.
- **Setup and by hand:** from 0.9.0, existing computers don't need setup run again or any `config.lua` or `/startup.lua` changes. Only run setup to add slots. From 0.8.0, follow the upgrade guide: the installer must replace `/startup.lua`, and you need to check every ATM's `currency` list **before** updating it.
- **Disk-making computer:** drag in `casino-setup.lua` from the **1.0.0 build's release** and run it. This also updates `manifest.lua`. Then remake all six disks: Bank, ATM, Roulette, Craps, Blackjack and Slots. Don't use one you built yourself: it's build 0, so computers on a numbered build will refuse its disks. If you won't use floppies, skip this.

**Slot machines:**

- **New package:** `slots`, with four machines. Each one needs an advanced monitor 1 wide and 2 tall, and a drive players can reach. A speaker is optional. One computer can run several, and can also run other games if their packages are the same version.
- **To add them:** update every computer to 1.0.0 first. Then install the Slots package **from the same build**. If you're adding it to a table computer, let its bets and payments finish and press Q first. Next, enroll the computer at the Bank as a **Table** (skip this if it already is one), then run `casino/setup`, add each machine as a table, and reboot. To change which machine one is, run setup again once it has nothing left to finish.
- **Bets:** set the limits at the Bank under **Tables**. They must allow at least one bet: the smallest are 1 for Cherry Row, 5 for Neon Sevens, and 10 for Thunder Peak and Open Plains. No `config.lua` changes are needed. Slots use its `sounds` and `confirmTime` settings, but not `chips` or `bettingTime`.
- **Fixed since build 10: symbols smeared into the monitor's border**, mostly on the left. Build 12 has this fix too. Odds, pays and saved data haven't changed.
- **House funds:** the Bank sets aside the biggest possible win before every spin. A 100 credit bet on a 500x machine needs 49,900 free. If there isn't enough, the bet is refused and nothing is taken.
- **The Bank needs no changes for slots.** They use the same bets and payouts as the other tables. Their saved data is new, so its version is 1.
- **The setup file now leaves out indentation and comments**, because it had become too big to drag in. The disks it makes are the same as before.

## 0.9.0: Remote updates

This is build 8, which doesn't have slots. Builds 10 and 12 are also called 0.9.0, but they were previews of 1.0.0 with slots. **If you're still on 0.8.0, go straight to 1.0.0** with [UPGRADE_1.0.0.md](UPGRADE_1.0.0.md). You need these notes as well as the 1.0.0 ones.

| File (path on the computer) | Change | Computers to update | Install disks |
|---|---|---|---|
| `/startup.lua` (a copy of `/casino/startup.lua`) | changed (finishes or undoes updates; remote updates never change it) | Bank, every ATM and table. **The installer must replace it** | all five |
| `/casino/startup.lua`, `/casino/main.lua` | changed (recovery, build checks and crash counting) | Bank, every ATM and table | all five |
| `/casino/build.lua` | **added** (build number) | same | all five |
| `/casino/lib/bundle.lua`, `/casino/lib/installer.lua`, `/casino/lib/updater.lua` | **added** (checking, installing and downloading builds) | same | all five |
| `/casino/lib/sha256.lua` | **added** (from `/reactor/sha256.lua`; can now hash in pieces) | same | all five |
| `/casino/lib/net.lua`, `/casino/lib/rng.lua`, `/casino/version.lua` | changed | same | all five |
| `/casino/config.default.lua` | changed (ATMs only take diamonds, worth 100 credits each) | every ATM. Bank and tables don't use these values, but get the file so their builds match | all five |
| `/casino/bank/rollout.lua`, `/casino/bank/updates.lua` | **added** (run updates, and the Updates page) | Bank | Bank |
| `/casino/bank/server.lua`, `/casino/bank/console.lua` | changed (update messages, and **U** opens the Updates page) | Bank | Bank |
| `/casino/atm/cashier.lua` | changed (works out the minimum cash-out, and which multiples it can pay) | every ATM | ATM |
| `/casino/atm/ui.lua` | changed (pauses before an update, with an "Updating" screen, and cash-out amounts are multiples it can pay) | every ATM | ATM |
| `/casino/table/runtime.lua` | changed (pauses before an update) | every table | Roulette, Craps, Blackjack |
| `/casino/play/roulette.lua` | changed (pauses before an update, with "Updating" messages) | Roulette tables | Roulette |
| `/casino/play/craps.lua` | changed (same) | Craps tables | Craps |
| `/casino/play/blackjack.lua` | changed (same) | Blackjack tables | Blackjack |
| `/reactor/sha256.lua` | **no longer used** | none. The installer leaves it there, and it's harmless | none |
| `/casino/manifest.lua`, `/casino/mkdisk.lua`, `/casino/install.lua` | changed | disk-making computer | none |

- **Updating from the Bank:** press **U** to see each computer's build and any update, then **U** again to review it. Nothing starts until you press **Y**. The Bank updates first, then one table, which you check before pressing **C** to update the rest. Any failure stops the update. You can pause or cancel it at any time, but a computer already replacing its files will finish.
- **Can be undone:** the Bank compares each computer's saved data with the new build. It says **unknown** if it can't tell, such as when a computer is offline and hasn't checked in.
- **Channels:** everything starts on **stable**. On the Updates page, press **H** to change that, or to put one table on **beta**. Only use nightly in a test world with its own bank. Changing channels never installs anything by itself.
- **The log** records each update that's started, paused, resumed, continued, retried or canceled, any computers skipped, and channel changes.

- **Installing:** the web installer and the floppies now use the same code. If installing is interrupted, the new `/startup.lua` finishes it on the next start, or you can run the installer again. If you kept your own `/startup.lua`, run the installer again. If you have your own code in `/startup.lua`, the installer asks before replacing it, and **remote updates won't work if you keep yours**.
- **Web installer:** installs the packages you name, and updates every casino package already on that computer, so they always match. Floppies still do one package at a time.
- **Undoing:** if a remote update crashes 3 times before its health check, the old build comes back, but only if the saved data versions match. A `HALT:` never counts as a crash. Floppy and web installs aren't undone.
- **Before an update:** new bets and ATM transactions are blocked, but ones already under way finish. Craps bets that are up stay up, with no rolls until the pause ends. Table open/closed settings don't change.
- **New messages:** check-ins now include build and update details. Balances, bets and their saved data haven't changed, so their data versions are all 1. The Bank also adds `/casino_data/bank/rollout.dat`, and updates use `/casino_update/`.
- **The Bank now connects to GitHub** about every 10 minutes to see which builds are available. It sends nothing about the casino. If it can't connect, it keeps the last result and the casino carries on.
- **Server HTTP rules** must allow `github.com`, `raw.githubusercontent.com` and `release-assets.githubusercontent.com` (where GitHub sends downloads).
- **Default payment:** new ATMs only take diamonds, worth 100 credits each. You can still list several items in `config.lua`. With only diamonds, cash-outs are in multiples of 100 credits, and anything left over stays on the card. The ATM's buttons add 100, 1000, 10k or 100k credits, and **MAX** rounds down to a multiple of 100. If a card has less than 100 credits, the ATM says "The minimum cash-out is 100". This all follows the `payout = true` items in `currency`: amounts go up by the biggest number that divides all their values evenly, and the minimum is the cheapest one's value. For example, items worth 25 and 10 mean steps of 5 and a minimum of 10. The ATM still pays the closest amount below if it can't pay an amount exactly.
- **By hand:** updates don't change `config.lua`, so an ATM that already lists `currency` there keeps its old items and values. An ATM whose `config.lua` leaves out `currency` switches to the new default when it updates. You don't need to run setup again.
- **Use the same `currency` on every ATM, including new ones.** If one ATM values diamonds at 100 and another at 25, players can deposit a diamond at the first and cash out four at the second.
  - **To keep your current items and values:** before updating any ATM, or adding a new one, make sure your current `currency` list is in every ATM's `config.lua`. On a new ATM, do this before players can use it.
  - **To switch to diamonds only:** let every ATM's transaction finish, then press Q on **all** of them. Update them all, and set `currency` in each `config.lua` to `currency = { { item = "minecraft:diamond", value = 100, payout = true } },` before any ATM is used again. Then reboot them. Until they all match, keep every ATM stopped, because a remote update restarts each one by itself. If you update remotely, switch `currency` before or after the rollout, not during it. Existing balances don't change, so if diamonds were worth 25, those credits buy a quarter as many diamonds. ATMs can't pay out other items left in the vault, so make sure it has enough diamonds.
- **The casino now has its own repo**, `cc-casino`.
- **Don't delete `/reactor/sha256.lua`** from a computer until everything on it is 0.9.0 or newer. Version 0.8.0 needs it, and so do the reactor programs.

## 0.8.0: Free cards at the ATM

| File (path on the computer) | Change | Computers to update | Install disks |
|---|---|---|---|
| `/casino/atm/cards.lua` | **added** (gives out new cards) | every ATM that will give out cards; other ATMs: optional | ATM |
| `/casino/atm/ui.lua` | changed (the new card screens, a reminder to eject cards, and card chest warnings) | same | ATM |
| `/casino/atm/setup.lua` | changed (chooses and tests the card chest) | same | ATM |
| `/casino/version.lua` | changed (new version number) | same. Bank and tables: optional | ATM. Others: optional |
| `/casino/manifest.lua` | changed (adds `cards.lua` to the ATM) | disk-making computer | none |

- **Only ATMs need updating.** The messages between computers haven't changed. The Bank already shows ATM warnings on its **cOmputers** page and dashboard, so it needs no update to show the card chest's. If you update a table, or add a game to its computer using a 0.8.0 disk, every game on that computer must be 0.8.0.
- **What you need:** a locked chest of **new, blank floppies** (dyed ones are fine). The chest and the ATM's drive must be on the same wired network, with their modems on and **not touching the computer**. Floppies don't stack, so a single chest holds 27 and a double chest holds 54.
- **Updating an ATM:** let its transaction finish and take out any card. Press Q, run the new ATM disk and take the disk out. Then **run `casino/setup`**: press Enter at the key disk prompt, then again to keep the Bank ID and key. Answer `y` to keep the devices and `y` to **Set up free cards?**, then choose the chest. With the drive empty, setup moves a floppy there and back, and only turns on free cards if that works. Finally, reboot. If you don't want free cards, skip setup and just reboot.
- **If the drive touches the computer:** connect it with a wired modem instead, then answer `n` to **Keep the current devices?** and choose them all again. Staging must be empty.
- **Turning free cards off:** run `casino/setup`, keep the devices, answer `y` to **Change or turn off free cards?**, then `n`.
- **How it works:** with the drive empty, a player presses **GET A FREE CARD**. The new card stays in the drive with 0 credits. Each ATM waits 30 seconds between cards. The wait slows down someone emptying the chest, but doesn't stop them, and it resets if the ATM restarts. If the ATM stops while making a card, the floppy is still in the chest or drive. If it's blank and in the drive, the player can activate it as usual.
- **Used floppies:** any floppy with a label, files or an account is put back in the chest, and the Bank shows a warning. Take it out of the chest. Don't store cards there: if the ATM stops while checking one, that card stays in the drive. If the ATM can't put one back, it stops giving out cards until it restarts. **Check its drive before you restart it.** The ATM doesn't take back a floppy if it notices that a player swapped it.
- **Warnings at the Bank:** 5 or fewer cards left, no cards left, can't reach the card chest, used floppies in it, or a floppy that couldn't be put back. If the vault is empty or can't be reached, that warning is shown instead.
- **If you copied files by hand**, copy every ATM file listed above together, then run setup as above and reboot.
- **Disk-making computer:** drag in the new `dist/casino-setup.lua`, run it and remake the ATM disk. If you copy files there by hand instead, copy every file listed above, including `manifest.lua`. `mkdisk.lua`, `install.lua` and `archive.lua` haven't changed. Every disk you make there will be version 0.8.0.
- **If you're updating from before 0.7.0**, read the notes for the versions in between too.
- **By hand:** nothing in `config.lua` changes.

## 0.7.0: Key disks

| File (path on the computer) | Change | Computers to update | Install disks |
|---|---|---|---|
| `/casino/lib/keydisk.lua` | **added** (writes, reads and erases key disks) | Bank. ATMs and tables: only before you next run setup there with a key disk | all five |
| `/casino/bank/console.lua` | changed (writes keys to floppies) | Bank | Bank |
| `/casino/setup.lua` | changed (uses key disks, and saves a working key until setup is finished) | same as `keydisk.lua` | all five |
| `/casino/version.lua` | changed (new version number) | same as `keydisk.lua` | all five |
| `/casino/manifest.lua` | changed (adds `keydisk.lua` to every package) | disk-making computer | none |

- **Using a key disk:** connect a disk drive to the Bank. Press **O**, choose **Enroll a computer**, then put in a blank floppy and answer `y`. Put that floppy in a drive on the new computer when its setup asks for it. Check the drive and bank ID it shows, then answer `y`. Once the key works, setup saves it and erases it from the floppy, so you can use the floppy again. You can still type the key instead.
- **Lost a key?** Press **O**, then choose **Copy a computer's key to a floppy**. The computer keeps the same key, so you don't need to revoke it.
- **Keep a key disk safe until it's erased.** Anyone who has it, or a copy of its file, can act as that computer. If one goes missing, revoke that computer's key and enroll it again, after letting its bets and transactions finish. The Bank won't write keys to player cards, floppies with other files, or floppies with any label except `Casino Key`. Install disks still never hold keys.
- **Only use drives players can't reach** for key disks. Setup won't use a key until you confirm it, because someone could leave a fake one in a drive. **Say no if you didn't put the disk there or the bank ID is wrong.**
- **If setup stops early:** a key that worked is kept in `/casino_data/key.dat` until setup is finished. At the key prompts, press Enter to keep it.
- **Updating:** the messages between computers haven't changed, so 0.6.0 ATMs and tables that are already set up keep working. First close the tables at the bank, and let play and ATM transactions finish. Press Q on the Bank, run the new Bank disk, take the disk out and reboot, then reopen the tables. If you update an ATM or table, do the same there. If several games share a computer, use a new disk for each before rebooting. You don't need to run setup again. If you're updating from before 0.6.0, read the 0.6.0 notes too.
- **If you copied files by hand**, copy every file listed above for that computer together, then reboot.
- **Disk-making computer:** drag in the new `dist/casino-setup.lua`, run it and remake the disks. If you copy files there by hand instead, copy every file listed above, including `manifest.lua`. `mkdisk.lua`, `install.lua` and `archive.lua` haven't changed. Every disk you make there will be version 0.7.0.
- **By hand:** nothing in `config.lua` changes.

## 0.6.0: Renaming tables and computers

| File (path on the computer) | Change | Computers to update | Install disks |
|---|---|---|---|
| `/casino/bank/ledger.lua` | changed (stores new names) | Bank | Bank |
| `/casino/bank/server.lua` | changed (sends each table its new name) | Bank | Bank |
| `/casino/bank/console.lua` | changed (**Rename** for tables, **Rename a computer**; a blank name now cancels enrolling) | Bank | Bank |
| `/casino/bank/dashboard.lua` | changed (shows new names) | Bank | Bank |
| `/casino/table/runtime.lua` | changed (shows its new name on the computer and in warnings) | every table: optional, but recommended | Roulette, Craps, Blackjack |
| `/casino/table/setup.lua` | changed (shows new names, and won't reuse one; **a blank table name now cancels** instead of adding a table with no name) | every table: same | Roulette, Craps, Blackjack |
| `/casino/setup.lua` | changed (gets new names from the bank; no difference on the Bank or ATMs) | Bank (with its update). Every table: same. ATMs: optional | all five (ATM: optional) |
| `/casino/version.lua` | changed (new version number) | same as `/casino/setup.lua` | same as `/casino/setup.lua` |

- **Only the Bank has to be updated to rename things.** Older tables and ATMs keep working. Until a table is updated, the bank's lists and dashboard show its new name, but its own computer, its setup and its warnings (which also appear on the dashboard) show the old one. A 0.6.0 table also works with an older bank, but can't be renamed there.
- **Renaming a table:** at the bank, press **T**, choose the table, then **Rename**. You can do this while people are playing. Its bets, limits, settings and profit are kept. The original name stays as its hidden ID: the table's page at the bank shows it as "Set up as", and it still appears in the log.
- **Renaming a computer:** at the bank, press **O**, then choose **Rename a computer** and enter its ID. Its key doesn't change, and it can keep running.
- **Names already in use:** the bank won't give two tables on one computer the same name. A removed table still counts if it's in the bank's list. Setup on an updated table computer won't reuse the current or original name of any table still set up there.
- **Don't remove and add a table just to rename it.** That still makes a new table with no history. If you add a table with a removed table's original name, it takes over that table's settings, profit and any new name.
- **Updating:** update the Bank first. Close the tables at the bank and let play and ATM transactions finish. Press Q on the Bank, run the new Bank disk, take the disk out and reboot. Then update the table computers the same way, and reopen the tables. If several games share a computer, run a new disk for every game installed there before you reboot: all its packages must be 0.6.0. You don't need to run setup again. Balances, keys, settings and bets are kept.
- **If you copied files by hand** instead of using a disk, copy every file listed above for that computer together, then reboot.
- **Don't go back to an older Bank version after renaming anything.** It can't read the renames in its records, so it might not start.
- **Disk-making computer:** drag in the new `dist/casino-setup.lua`, run it, and remake the disks you need. If you copy files there by hand instead, copy every file listed above. `manifest.lua`, `mkdisk.lua`, `install.lua` and `archive.lua` haven't changed. Every disk you make there will be version 0.6.0.
- **By hand:** nothing in `config.lua` changes.

## 0.5.0: Bank dashboard

| File (path on the computer) | Change | Computers to update | Install disks |
|---|---|---|---|
| `/casino/bank/dashboard.lua` | added | Bank | Bank |
| `/casino/bank/console.lua` | changed (**D** key, and the dashboard's status on the overview) | Bank | Bank |
| `/casino/lib/pix.lua`, `/casino/lib/ui.lua`, `/casino/lib/devices.lua`, `/casino/table/widgets.lua` | added to the Bank (the files themselves haven't changed) | Bank | Bank |
| `/casino/version.lua` | changed (new version number only) | Bank. ATMs and tables: optional | Bank. Others: optional |
| `/casino/manifest.lua` | changed (adds the new Bank files) | disk-making computer | none |

- **Only the Bank needs updating.** ATMs and tables keep working as they are, and the messages between computers haven't changed. If you do update one, or add a game to a computer using a 0.5.0 disk, every package on that computer must be 0.5.0.
- **Updating the Bank:** bets, payouts and ATM transactions wait while the bank is stopped, so first close the tables at the bank and let play and ATM transactions finish. Press Q on the bank, run the new Bank disk, take the disk out and reboot. Then reopen the tables. You don't need to run setup again. Balances, keys and settings are kept.
- **If you copied the Bank's files by hand** instead of using a disk, copy every file listed above for the Bank together, then reboot.
- **Choosing the monitor:** connect an advanced monitor (3x2 or larger) where only admins can see it, then press **D** on the bank's console. The choice is remembered after a restart. The dashboard is off until you choose one.
- **Disk-making computer:** copy over everything in the Bank section of `FILES.md` and the new `casino/manifest.lua`, then run `casino/mkdisk bank`. The other disk-making files haven't changed since 0.3.0. If you're updating from before 0.3.0, also copy `casino/archive.lua`, `install.lua` and `mkdisk.lua`. Every disk you make there will be version 0.5.0.
- **By hand:** nothing in `config.lua` changes.

## 0.4.0: Blackjack

| File (path on the computer) | Change | Computers to update | Install disks |
|---|---|---|---|
| Everything in the **Blackjack** section of `FILES.md` | added | each new Blackjack table computer | Blackjack (new) |
| `/casino/version.lua` | changed (new version number only) | Roulette and Craps tables: **only if they'll also run blackjack**. Bank and ATMs: optional | Roulette and Craps: only for those computers. Bank and ATM: optional |
| `/casino/manifest.lua` | changed (adds Blackjack) | disk-making computer | none |

- **Blackjack on its own computer:** nothing else has to be updated. Roulette, craps, the bank and ATMs haven't changed, and neither have the messages between computers.
- **Blackjack with other games on one computer:** every game there must be 0.4.0. Close its tables at the bank and let their bets and payments finish, then press Q on the computer. Run a new disk for each game already there, then the Blackjack disk. Between disks, it's normal for the casino to say that packages need updating. Then run `casino/setup` to add the blackjack table, reboot, and reopen the tables at the bank.
- **Updating anything installed from a disk:** stop the casino, use a new disk, then reboot. Don't copy the files by hand, because the casino won't start if `version.lua` doesn't match the install record. If you originally copied its files by hand, copy every changed file for that computer together. You don't need to run setup again unless you're adding a table.
- **Blackjack tables:** install with the new Blackjack disk and enroll each computer at the bank as a **Table**. Lock the computer away, because its files show which cards come next. Doubles, splits and insurance are extra bets that can go over the table maximum, so leave room for them in the house funds.
- **Disk-making computer:** copy over everything in the Blackjack section of `FILES.md` and the new `casino/manifest.lua`. The other disk-making files haven't changed since 0.3.0. If you're updating from before 0.3.0, also copy `casino/archive.lua`, `install.lua` and `mkdisk.lua`. Then run `casino/mkdisk blackjack`. Every disk you make there will be version 0.4.0.
- **By hand:** nothing. Blackjack uses the same `config.lua` settings as the other games.

## 0.3.0: Craps

| File (path on the computer) | Change | Computers to update | Install disks |
|---|---|---|---|
| Everything in the **Craps** section of `FILES.md` | added | each new Craps table computer | Craps (new) |
| `/casino/table/runtime.lua` | changed (lets a game use its own money code) | Roulette tables: optional, **unless they'll also run craps** | Roulette: same |
| `/casino/table/setup.lua` | changed (also checks for bets that are still up) | Roulette tables: same | Roulette: same |
| `/casino/table/widgets.lua` | changed (two glowing colors at once) | Roulette tables: same | Roulette: same |
| `/casino/version.lua` | changed | Roulette tables: same. Bank and ATMs: optional | Roulette: same. Bank and ATM: optional |
| `/casino/manifest.lua` | changed (adds Craps) | disk-making computer | none |
| `/casino/mkdisk.lua`, `/casino/install.lua` | changed (disks are now compressed) | disk-making computer | none |
| `/casino/archive.lua` | added (compresses install disks) | disk-making computer | none |

- **Craps on its own computer:** nothing else has to be updated. The messages between computers haven't changed, and roulette, the bank and ATMs work the same as before.
- **Craps and roulette on one computer:** both must be 0.3.0. Stop the casino (press Q) and run the new Roulette disk, then the new Craps disk. Then run `casino/setup` to add the craps table, and reboot. Between the two disks, the casino may say that packages need updating. That's normal.
- **Updating anything installed from a disk:** stop the casino, use a new disk, then reboot. Don't copy the files by hand, because the casino won't start if `version.lua` doesn't match the install record. If you originally copied its files by hand, copy every changed file for that computer together. You don't need to run setup again unless you're adding a table.
- **Craps tables:** install with the new Craps disk and enroll each computer at the bank as a **Table**. Keep its chunk loaded, and make sure the house has enough funds. The house sets aside enough to cover each bet from the start, and craps bets can stay up for many rolls, so those funds stay tied up longer than in roulette.
- **Disk-making computer:** copy over everything in the Craps section of `FILES.md` (this includes the changed shared files) and all four `maker` files: `casino/archive.lua` (new), `install.lua`, `manifest.lua` and `mkdisk.lua`. **Update them all together:** the old ones can't make a craps disk because it's too big without compression. Then run `casino/mkdisk craps`. Every disk you make there will be version 0.3.0.
- **Install disks:** each disk now holds its files in one compressed archive, so every package fits easily. You install the same way as before. The installer checks every file before it changes anything. Disks you made before still work on new computers, but they can't go over a newer version.
- **By hand:** nothing. Craps uses the same `config.lua` settings as roulette. Bet limits at the bank apply to all of a player's bets in play, odds included.

## 0.2.0: Roulette

| File (path on the computer) | Change | Computers to update | Install disks |
|---|---|---|---|
| Everything in the **Roulette** section of `FILES.md` | added | each new Roulette table computer | Roulette (new) |
| `/casino/config.default.lua` | changed (table settings added) | Bank and ATMs: optional | Bank and ATM: optional |
| `/casino/lib/conf.lua` | changed (checks the table settings) | Bank and ATMs: optional | Bank and ATM: optional |
| `/casino/version.lua` | changed | Bank and ATMs: optional | Bank and ATM: optional |
| `/casino/manifest.lua` | changed (adds Roulette and smaller disk copies) | disk-making computer | none |
| `/casino/mkdisk.lua` | changed (makes smaller disk copies) | disk-making computer | none |

- **Bank and ATMs:** version 0.1.0 works with roulette tables, and nothing they do has changed, so you don't need to update them. If you do update one that was installed from a disk, **use a new install disk and don't copy the files by hand**. The casino won't start if `version.lua` doesn't match the install record. If you originally copied its files by hand, copy all three together. Then reboot it. There's no set order, and setup doesn't need to be run again.
- **Roulette tables:** install with the new Roulette disk, then enroll each computer at the bank as a **Table**. Before anyone can bet, move credits to the house.
- **Disk-making computer:** copy over everything in the Roulette section of `FILES.md`, plus the new `casino/manifest.lua` **and** `casino/mkdisk.lua`. With the old `mkdisk.lua`, the Roulette package doesn't fit on a floppy. Then run `casino/mkdisk roulette`. It'll be version 0.2.0, so any Bank or ATM disks you make there will be too.
- **Disk copies:** files on install disks no longer have indentation or comment lines (except `config.default.lua`). They're the same program, and line numbers in errors still match.
- **By hand:** nothing. Any setting missing from your `config.lua` uses the default.

## 0.1.0: Bank and ATM (first version)

| File (path on the computer) | Change | Computers to update | Install disks |
|---|---|---|---|
| Everything in the **Bank** section of `FILES.md` | added | new Bank computer | Bank |
| Everything in the **ATM** section of `FILES.md` | added | each new ATM | ATM |

- **Order:** set up the Bank first, then enroll each ATM at the bank.
- **Disk-making computer:** copy over the Bank, ATM and `maker` lists in `FILES.md`, then run `casino/mkdisk bank` and `casino/mkdisk atm`.
- **By hand:** check the item values in `/casino/config.lua` on every ATM before players use it. All ATMs need the same values.
