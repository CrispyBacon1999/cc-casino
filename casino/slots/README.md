# Adding a slot machine

Each machine is one file in `casino/slots/machines/`. The file name is the machine's ID (letters and numbers only). Copy one that's close to what you want:

| File | Machine | Shows how to use |
|---|---|---|
| `cherry.lua` | Cherry Row | one line, and pays for one or two symbols |
| `sevens.lua` | Neon Sevens | several lines, groups ("any bar"), blanks and wilds that double wins |
| `thunder.lua` | Thunder Peak | 5 reels, wilds added at random, and free spins |
| `plains.lua` | Open Plains | 243 ways, hold and respin, and a pick bonus |

Then:

1. Run `luajit sim/casino/slots_odds.lua 1000000 <id>` to see what it pays back, and adjust the pays or strips. The machines here pay back 93% to 96%. **Over 100%, players can drain the house.** Use at least 5 million rounds for a machine with bonuses.
2. Add the file to the `slots` package in `casino/manifest.lua`, and to the Slots section of `casino/FILES.md`. Without this, it won't be installed.
3. Add its ID to the list in `tests/casino_slots.test.lua`, then run the tests. They find most mistakes, including art that can't be drawn properly. **They don't check what a new machine pays back**, so always do step 1.
4. Rebuild the setup file with `python3 sim/casino/make_bundle.py`, and list the changes in `casino/CHANGELOG.md`.

## The file

| Field | What it's for |
|---|---|
| `name`, `title`, `about` | `title` is the block lettering: about 6 letters, and the tests check that it fits |
| `reels`, `rows` | up to 5 reels and 4 rows |
| `lines` or `ways = true` | `S.lines(reels, count)` gives standard lines for 3 or 5 reels with 3 rows. In your own lines, each digit is the row crossed on that reel, such as `"12321"` |
| `cost` | coins per spin. A bet is `cost` times the player's bet level, so it's also the smallest bet |
| `maxWin` | the most a whole round can pay, as a multiple of the bet. **The bank reserves this much, less the bet, before every spin.** At 500x, a 100 credit bet needs 49,900 free in the house |
| `symbols` | one character each: `name`, `pays = { [3] = 10 }` (in coins, not multiplied by the bet), `wild`, `mult` (wilds only), `scatter`, `group`, and either `art` or `letter` and `color` |
| `order` | every symbol, in the order the pays screen lists them |
| `groups` | such as `bars = { name = "Any bars", pays = { [3] = 6 } }` (lines only) |
| `strips` | one string per reel. Each character is one stop, and every stop is equally likely |
| `otherStrips` | extra sets of strips by name, such as for free spins |
| `features` | its bonuses (see below) |
| `rules` | lines for the rules screen, up to 15 characters each |
| `tease` | `{ symbol, need }`: the reels left slow down when only one more is needed |
| `palette` | colors to change (see `casino/themes/slots.lua`) |
| `sounds` | sounds to change or add, such as `bolt = { { 0, "snare", 4, 0.9 } }`. A step is `{ seconds, instrument, pitch 0-24, volume }` or `{ seconds, sound = "minecraft:...", volume = 0.6 }` |

**Art:** rows of palette colors (`0` to `f`), where `.` shows the background. Symbols are up to 10 x 12 pixels with 3 reels, or 6 x 12 with 5 reels (9 pixels tall with 4 rows). **Each 2 x 3 block can only use two colors**, counting the background. Leave the last column empty with 5 reels, or symbols will touch.

## Bonuses

`casino/slots/features.lua` has `freeSpins`, `strike` (changes random symbols), `holdAndRespin` and `pickBonus`. A machine can use several, and can have its own functions in its own file:

```lua
features = {
  { after = function(round, step)                -- runs after every spin(), free ones too
    if step.mode == "base" and round:chance(1, 100) then
      round:say(step, "bonus", "LUCKY RESPIN")   -- shows a message, and plays the "bonus" sound
      round:spin({ mode = "lucky", mult = 3 })   -- wins pay x3
    end
  end },
}
```

| In a feature | What it does |
|---|---|
| `round:spin{ mode, mult, strips, left }` | spins every reel and runs the features again. Use a `mode` other than `"base"`, or bonuses can start themselves again |
| `round:respin(step, cells, { pays = true })` | keeps some cells and spins the others. Doesn't run features |
| `round:scoreStep(step)` | pays for a respin that hasn't paid yet. It must be the last step |
| `round:put(step, cells, symbol, name)` | changes symbols before wins are counted. Only in `change(round, step)` |
| `round:pick(prizes, count, title)` | the player opens boxes (up to 9). Returns the prizes won |
| `round:award(coins, show)` | pays any other prize, such as from a wheel. `show` is saved, but nothing draws it yet |
| `round:say(step, name, text)` | shows a message and plays a sound. Each step has one message |
| `round:chance(n, of)`, `round:choose(list)` | random choices. **Never use `math.random`** |
| `round:over()` | true at the maximum win or 60 steps. **Check it in every loop**: after that, `spin`, `respin`, `pick` and `award` return nil |
| `round.data` | somewhere to keep things while the round is worked out. It isn't saved |

`S.find(round.m, step.final or step.grid, "AB")` lists the cells that show those symbols.

**The whole round is worked out and saved before anything is shown.** A bonus can't wait for the player. For a pick bonus, the prizes are shuffled first and each box opened shows the next one, so every box has the same chance.

Free spins, respins and boxes work on any machine. A new kind of step, such as a wheel, also needs its own drawing code in `casino/play/slots.lua` and `casino/views/slots.lua`. Until then, `award` just shows its message and adds to the win.
