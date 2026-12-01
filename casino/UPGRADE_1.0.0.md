# Upgrading to 1.0.0

If stable is a newer 1.0.x build, such as 1.0.1, use that one. Wherever this guide says 1.0.0, look for that version instead.

- **From 0.9.0 (build 8, 10 or 12):** use [Update from the Bank](#update-from-the-bank-090).
- **From 0.8.0:** use [Visit each computer](#visit-each-computer-080). You can skip 0.9.0.

Wait until **stable** is a 1.0.0 build. [channels.json](https://raw.githubusercontent.com/CrispyBacon1999/cc-casino/channels/channels.json) shows each channel's `build` and `version`.

## Update from the Bank (0.9.0)

1. Let players know, and **back up the whole world**. Never restore just one computer.
2. At the Bank, press **U**. Check that every computer is online, and that none say **needs a visit**. To fix one that does, follow [step 3](#3-update-the-tables-and-atms) there after the other computers have updated. Then reboot it.
3. The Updates page must show **1.0.0** and the stable build number. If it doesn't, press **C** to check now. If you're on nightly or beta, press **H** to switch to stable, but **only once stable is 1.0.0**. Before that, stable is build 8, so a Bank on build 10 or 12 would offer to go back to it. If you see **WARNING: this goes back to an older build**, press **N**.
4. Press **U** to review the update, then **Y** to start. The Bank updates first, then one table.
5. When it asks, play a round at that table. Then press **C** to update the rest.
6. Check that every computer shows the same build. Offline ones need to update too. Then do a small deposit and cash-out at each ATM.

You don't need to run setup again or change `config.lua`. To add slots, see [Adding slot machines](#adding-slot-machines).

## Visit each computer (0.8.0)

You need to visit each computer once. After that, you can send updates from the Bank. You don't need to run setup or enroll computers again. Keys, balances, bets and `config.lua` stay the same.

## Before you start

1. **Choose one build and use it on every computer.** Use its number in place of `BUILD` below. Use **stable**'s build, and check that its `version` is 1.0.0.
2. **Check that every computer is on 0.8.0.** At the Bank, press **O** to see each online table and ATM's version. For the Bank, press **Q**, answer `y`, run `edit /casino/version.lua`, then exit without saving and type `reboot`. Follow `CHANGELOG.md` to update any older ones first.
3. **Check that downloads work.** The server must allow `github.com`, `raw.githubusercontent.com` and `release-assets.githubusercontent.com`. Run these on a spare computer that doesn't run the casino:
   ```
   wget https://raw.githubusercontent.com/CrispyBacon1999/cc-casino/channels/channels.json channels.json
   wget https://github.com/CrispyBacon1999/cc-casino/releases/download/build-BUILD/get.lua get.lua
   ```
   If either fails, fix the server's HTTP rules. Floppies can install 1.0.0 without HTTP, but remote updates need it.
4. **Check the prices in each ATM's `/casino/config.lua`.** Its `currency` list must be the same on every ATM. If it's there, your current prices stay. **If it's missing, add your current list now**, or that ATM will switch to diamonds only, at 100 credits each. To switch on purpose, see [Switching to diamonds](#optional-switching-to-diamonds).
5. **Move any code of your own out of `/startup.lua`.** The installer has to replace that file, or remote updates won't work.

## 1. Stop everything

1. At the Bank, press **T** and close every table. Let all rounds and payments finish, and wait for every craps bet to come down.
2. Let every ATM transaction finish, and have players take their cards.
3. Press **Q** on every table and ATM. Then press **Q** on the Bank and answer `y`.
4. **Back up the whole world now.** The installer can't go back to 0.8.0. If you have to, restore the whole world, never just one computer.

## 2. Update the Bank first

1. On the Bank, run this (Ctrl+V pastes it):
   ```
   wget run https://github.com/CrispyBacon1999/cc-casino/releases/download/build-BUILD/get.lua
   ```
2. If it asks to replace `/startup.lua`, answer `y`.
3. When it says **Update finished**, type `reboot`.

## 3. Update the tables and ATMs

Run the same command on each one, then type `reboot`. It updates every game on that computer together. **If you're switching to diamonds, don't reboot any ATMs yet.** Follow those steps instead.

**If something goes wrong:**
- **It says "Say what to install":** the files were copied by hand. Add a space and the package name to the end of the command: `bank`, `atm`, `roulette`, `craps`, `blackjack` or `slots`. If the computer runs several games, list them all.
- **It says "Nothing was changed":** fix the problem shown, then run it again. If it's out of space, don't delete anything in `/casino` or `/casino_data`.
- **It was interrupted:** run the same command again. If the casino has started, press **Q** first (on the Bank, also answer `y`).
- **You can't use downloads:** see [Using floppies](#using-floppies-instead).

## 4. Check it, then reopen

1. At the Bank, press **U**. Every computer should show the same build number, and none should say **needs a visit**. If one does, run the installer there again and let it replace `/startup.lua`. If one is offline, check that it was rebooted.
2. Make a small deposit and cash-out at each ATM.
3. Press **T** and open one table. Play a round, then open the rest.
4. When the next stable build is out, send it to every computer from the Bank. Press **U** to open Updates, **U** again to review it, then **Y** to start. When it asks you to check the first table, play a round there before pressing **C**.

## Adding slot machines

Do this after every computer is on 1.0.0. Each machine needs an advanced monitor 1 wide and 2 tall, and a drive players can reach. On a new computer, **don't connect that drive until the installer or setup has started**.

1. If the computer already runs tables, close them at the Bank and let all their bets and payments finish. Then press **Q** on the computer.
2. Use the build number your other computers show at the Bank:
   ```
   wget run https://github.com/CrispyBacon1999/cc-casino/releases/download/build-BUILD/get.lua slots
   ```
3. If it's a new computer, enroll it at the Bank as a **Table**.
4. Run `casino/setup`, add each machine as a table, then type `reboot`.
5. At the Bank, press **T** and set each machine's limits. Make sure the house has enough free credits for its biggest win (see [FILES.md](FILES.md)). Then open the machines and any tables you closed.

## Optional: switching to diamonds

Existing credits keep their number but buy fewer diamonds: if diamonds were worth 25, they buy a quarter as many. **Never run ATMs with different prices**, or players can get extra diamonds. If you're coming from 0.8.0, do this during step 3, while every ATM is stopped. From 0.9.0, do it before or after the update, never during it. Let every ATM transaction finish, press **Q** on every ATM, then skip to step 2:

1. Update every ATM, but don't reboot any yet.
2. On each one, run `edit /casino/config.lua`. Replace the whole `currency = { ... },` list with this, then save:
   ```lua
   currency = { { item = "minecraft:diamond", value = 100, payout = true } },
   ```
3. Put enough diamonds in every vault. ATMs can't pay out any other items left there.
4. Check that every ATM's list matches, then reboot them all. Cash-outs will be in multiples of 100.

## Using floppies instead

1. Download `casino-setup.lua` from the **same build's** [release](https://github.com/CrispyBacon1999/cc-casino/releases). Don't use the one in `dist/`, because it's build 0.
2. Drag it onto your disk-making computer, run `casino-setup` and make the floppies you need: Bank, ATM, Roulette, Craps, Blackjack or Slots.
3. Follow the same order as above, but run `disk/install` instead of the `wget` command. Use your own drive, and take the floppy out when it asks.
4. If a computer runs several games, use every game's floppy **before you reboot it**. The casino won't start until they all match.

## What changes

From 0.8.0, every computer gets new files, including `/startup.lua`. From 0.9.0, `/startup.lua` doesn't change. The 1.0.0 and 0.9.0 sections of [CHANGELOG.md](CHANGELOG.md) list them all. Leave `/reactor/sha256.lua` alone until everything on that computer is 1.0.0. Keep it if reactor programs use it.
