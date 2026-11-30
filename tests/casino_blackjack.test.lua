-- Blackjack rules: set-up hands, random rounds and the dealer's exact odds.
package.path = "/?.lua;/?/init.lua;" .. package.path
local B = require("casino.games.blackjack")
local Rng = require("casino.lib.rng")
local T = ccunit

local R = { A = 1, J = 11, Q = 12, K = 13 }
for i = 2, 10 do R[tostring(i)] = i end
-- "A 10 K" -> spades; "Kh" hearts, "Kc" clubs, "Kd" diamonds
local SUIT = { s = 0, h = 13, c = 26, d = 39 }
local function cards(text)
  local out = {}
  for r, s in text:gmatch("([%dAJQK]+)([shcd]?)") do out[#out + 1] = R[r] + SUIT[s ~= "" and s or "s"] end
  return out
end
local function shoe(text) return { cards = cards(text), pos = 1 } end
local none = { shuffle = function() error("shuffled", 0) end }

-- Deal order: each player, dealer's up card, each player, dealer's hole card.
local function deal(text, bets)
  local list = {}
  for i, b in ipairs(bets or { 10 }) do list[i] = { seat = i, acct = "d" .. i, bet = b } end
  local s = shoe(text)
  return B.deal(s, list, none), s
end
local function play(text, actions, bets)
  local r, s = deal(text, bets)
  for a in (actions or ""):gmatch("%a+") do B.act(r, s, none, a) end
  if r.phase == "dealer" then B.dealerPlay(r, s, none) end
  return r, s
end
local function result(text, actions, bets) return B.results((play(text, actions, bets)))[1] end

T.test("cards: ranks, suits and totals, with aces as 1 or 11", function()
  T.eq(B.label(1), "A"); T.eq(B.suit(1), "spade"); T.eq(B.label(52), "K"); T.eq(B.suit(52), "diamond")
  T.eq(B.label(23), "10"); T.eq(B.suit(23), "heart")
  for text, want in pairs({ ["A K"] = { 21, true }, ["A A"] = { 12, true }, ["A A 9"] = { 21, true }, ["A A 10"] = { 12, false },
    ["A 6"] = { 17, true }, ["A 6 10"] = { 17, false }, ["K Q J"] = { 30, false }, ["A A A A A A A A A A A"] = { 21, true },
    ["5 A 5 A"] = { 12, false } }) do
    T.eq({ B.value(cards(text)) }, want, text)
  end
end)

T.test("shoe: six full decks, shuffled, and replaced at about 75% used", function()
  local s = B.newShoe(Rng.fromSecret("shoe"))
  T.eq(#s.cards, 312)
  local n = {}
  for _, c in ipairs(s.cards) do n[c] = (n[c] or 0) + 1 end
  for c = 1, 52 do T.eq(n[c], 6) end
  s.pos = 234; T.eq(B.needShuffle(s), false)
  s.pos = 235; T.eq(B.needShuffle(s), true)
  local other = B.newShoe(Rng.fromSecret("other"))
  T.neq(other.cards, s.cards)
end)

T.test("dealing goes in seat order, and players act in seat order", function()
  local s = shoe("2 3 9 4 5 7")
  local r = B.deal(s, { { seat = 4, acct = "d4", bet = 5 }, { seat = 1, acct = "d1", bet = 5 } }, none)
  T.eq(r.players[1].acct, "d1"); T.eq(r.players[1].hands[1].cards, cards("2 4"))
  T.eq(r.players[2].hands[1].cards, cards("3 5")); T.eq(r.dealer, cards("9 7"))
  T.eq(r.turn, { player = 1, hand = 1 })
  B.act(r, s, none, "stand"); T.eq(r.turn, { player = 2, hand = 1 })
  B.act(r, s, none, "stand"); T.eq(r.phase, "dealer"); T.eq(B.options(r), nil)
end)

T.test("wins, losses, pushes and busts pay the right amounts", function()
  local function is(text, actions, what, credit, won, lost)
    local r = result(text, actions)
    T.eq({ r.hands[1], r.credit, r.won, r.lost }, { what, credit, won, lost }, text)
  end
  is("10 10 9 8", "stand", "win", 20, 10, 0)
  is("10 10 8 9", "stand", "lose", 0, 0, 10)
  is("10 10 8 8", "stand", "push", 10, 0, 0)
  is("10 10 6 8 K", "hit", "bust", 0, 0, 10)
  is("10 6 7 10 K", "stand", "win", 20, 10, 0) -- the dealer busts
  is("10 10 2 7 4 5", "hit hit", "win", 20, 10, 0) -- 21 stands by itself
end)

T.test("blackjack pays 3:2 rounded down, pushes against blackjack, and beats 21", function()
  for bet, win in pairs({ [1] = 1, [2] = 3, [5] = 7, [10] = 15, [25] = 37 }) do
    local r = result("A 9 K 8", "", { bet })
    T.eq({ r.hands[1], r.won, r.credit }, { "blackjack", win, bet + win })
  end
  local r = result("A K K A"); T.eq({ r.hands[1], r.credit, r.won, r.lost }, { "push", 10, 0, 0 })
  -- dealer ends on 21 with three cards: still loses to blackjack
  -- (players get A K and 10 9; the dealer gets 6 5, then 10)
  local out = B.results((play("A 10 6 K 9 5 10", "stand", { 10, 10 })))
  T.eq(out[1].hands[1], "blackjack"); T.eq(out[2].hands[1], "lose")
end)

T.test("the dealer checks for blackjack under a ten at once, and under an ace after insurance", function()
  local r = deal("9 K 9 A")
  T.eq(r.phase, "done"); T.eq(r.dealerBJ, true); T.eq(B.results(r)[1].lost, 10)
  r = deal("9 A 9 K")
  T.eq(r.phase, "insurance"); T.eq(B.options(r), nil)
  B.closeInsurance(r)
  T.eq(r.phase, "done"); T.eq(B.results(r)[1].lost, 10)
  r = deal("9 A 9 9"); B.closeInsurance(r); T.eq(r.phase, "play")
  T.eq(deal("9 5 9 A").phase, "play") -- can't be blackjack, so no check
end)

T.test("insurance: costs half, pays 2:1, and can be different for each player", function()
  local r = deal("9 A A 9 K K", { 10, 25 })
  T.eq(B.insuranceCost(r.players[1]), 5); T.eq(B.insuranceCost(r.players[2]), 12)
  B.insure(r, 1, true); T.eq(B.insuranceDone(r), false)
  T.raises(function() B.insure(r, 1, false) end, "already")
  B.insure(r, 2, true); T.eq(B.insuranceDone(r), true)
  B.closeInsurance(r)
  local out = B.results(r)
  T.eq({ out[1].credit, out[1].insurance, out[1].won, out[1].lost, out[1].stake }, { 15, "win", 10, 10, 15 })
  -- blackjack and insurance against blackjack: the bet pushes, insurance wins
  T.eq({ out[2].hands[1], out[2].credit, out[2].won, out[2].stake }, { "push", 25 + 36, 24, 37 })
  local s
  r, s = deal("10 A 9 8")
  B.insure(r, 1, true); B.closeInsurance(r)
  B.act(r, s, none, "stand"); B.dealerPlay(r, s, none)
  out = B.results(r)[1]
  T.eq({ out.hands[1], out.insurance, out.credit, out.lost, out.stake }, { "push", "lose", 10, 5, 15 })
  T.eq(B.insuranceCost({ bet = 1 }), 0)
end)

T.test("the dealer stands on every 17, and only draws if a hand needs it", function()
  local r, s = deal("10 6 8 A 5") -- soft 17
  B.act(r, s, none, "stand"); B.dealerPlay(r, s, none)
  T.eq(r.dealer, cards("6 A"))
  r = play("10 2 6 3 K 9 9", "hit") -- the only player busts
  T.eq(r.dealer, cards("2 3"))
  r = play("A 2 K 3 9 9") -- the only player has blackjack
  T.eq(r.dealer, cards("2 3"))
  r = play("10 2 9 3 2 A 8 5", "stand") -- 2 3 2 A is soft 18
  T.eq(r.dealer, cards("2 3 2 A"))
end)

T.test("double: doubles the bet, takes exactly one card, and only on two cards", function()
  local r = result("6 6 5 10 10 10", "double")
  T.eq({ r.hands[1], r.stake, r.credit, r.won }, { "win", 20, 40, 20 })
  r = result("6 6 5 10 2 10", "double") -- a low total still stands
  T.eq({ r.hands[1], r.credit }, { "win", 40 })
  r = result("10 6 5 10 10", "double"); T.eq({ r.hands[1], r.lost }, { "bust", 20 })
  local round, s = deal("2 6 3 10 2 5")
  T.eq(B.options(round).double, true); T.eq(B.options(round).cost, 10)
  B.act(round, s, none, "hit")
  T.eq(B.options(round).double, false)
  T.raises(function() B.act(round, s, none, "double") end, "allowed")
end)

T.test("split: each hand gets a card and plays in order; double after a split is allowed", function()
  local r, s = deal("8 6 8 10 3 2 10 10 K")
  T.eq(B.options(r).split, true)
  B.act(r, s, none, "split") -- 8 3 and 8 2
  T.eq(#r.players[1].hands, 2); T.eq(r.turn.hand, 1); T.eq(B.options(r).double, true)
  B.act(r, s, none, "double"); T.eq(r.turn.hand, 2) -- 21
  B.act(r, s, none, "hit"); -- 20
  T.eq(B.options(r).double, false)
  B.act(r, s, none, "stand")
  B.dealerPlay(r, s, none) -- 26
  local out = B.results(r)[1]
  T.eq(out.hands, { "win", "win" }); T.eq({ out.stake, out.credit, out.won }, { 30, 60, 30 })
end)

T.test("split: up to four hands, any two tens, and never different values", function()
  local r, s = deal("8 6 8 10 8 8 2 3 8 8 8 8")
  B.act(r, s, none, "split"); B.act(r, s, none, "split")
  T.eq(#r.players[1].hands, 3)
  while not B.options(r).split do B.act(r, s, none, "stand") end
  B.act(r, s, none, "split")
  T.eq(#r.players[1].hands, 4)
  while B.options(r) do
    T.eq(B.options(r).split, false)
    B.act(r, s, none, "stand")
  end
  T.eq(B.options((deal("10 6 K 9"))).split, true)
  T.eq(B.options((deal("9 6 10 9"))).split, false)
end)

T.test("split aces: one card each, no more decisions, and 21 isn't blackjack", function()
  local r, s = deal("A 6 A 10 K A K")
  B.act(r, s, none, "split") -- A K and A A
  T.eq(r.phase, "dealer"); T.eq(#r.players[1].hands, 2)
  T.eq(B.isBlackjack(r.players[1].hands[1]), false)
  B.dealerPlay(r, s, none)
  local out = B.results(r)[1]
  T.eq(out.hands, { "win", "win" }); T.eq(out.won, 20) -- 1:1, not 3:2
  -- split tens that make 21 also pay 1:1 and stand by themselves
  r, s = deal("K 6 Q 10 A 5 K")
  B.act(r, s, none, "split"); T.eq(r.turn.hand, 2)
end)

T.test("a round that empties the shoe reshuffles only the cards not on the table", function()
  local rng = Rng.fromSecret("long")
  local s = B.newShoe(rng)
  s.pos = 309 -- four cards left: exactly enough to deal
  local r
  repeat -- find a deal that leaves a hand to play
    s = B.newShoe(rng); s.pos = 309
    r = B.deal(s, { { seat = 1, acct = "d1", bet = 5 } }, rng)
  until r.phase == "play"
  T.eq(s.pos, 313)
  B.act(r, s, rng, "hit")
  T.eq(#s.cards, 308); T.eq(s.pos, 2)
  local n = {}
  local function count(list) for _, c in ipairs(list) do n[c] = (n[c] or 0) + 1 end end
  count(s.cards); count(r.dealer)
  local hand = r.players[1].hands[1].cards
  count({ hand[1], hand[2] }) -- the third came from the new shuffle
  for c = 1, 52 do T.eq(n[c], 6) end
end)

-- a whole random round; on_step sees every step
local function randomRound(s, rng, bets, on_step)
  local list = {}
  for i, b in ipairs(bets) do list[i] = { seat = i, acct = "d" .. i, bet = b } end
  local r = B.deal(s, list, rng)
  local stake, risk = {}, {}
  for i, b in ipairs(bets) do stake[i], risk[i] = b, B.risk("bet", b) end
  if r.phase == "insurance" then
    for i, p in ipairs(r.players) do
      local take = math.random() < 0.5 and B.insuranceCost(p) > 0
      B.insure(r, i, take)
      if take then
        stake[i] = stake[i] + B.insuranceCost(p)
        risk[i] = risk[i] + B.risk("insurance", B.insuranceCost(p))
      end
    end
    B.closeInsurance(r)
  end
  while r.phase == "play" do
    local o, i = B.options(r), r.turn.player
    local a = math.random(1, 5)
    a = a == 1 and o.split and "split" or a <= 2 and o.double and "double" or a <= 4 and "hit" or "stand"
    if o.split and math.random() < 0.8 then a = "split" end
    if a == "split" or a == "double" then
      stake[i] = stake[i] + o.cost
      risk[i] = risk[i] + B.risk(a, o.cost)
    end
    B.act(r, s, rng, a)
    if on_step then r, s = on_step(r, s) end
  end
  if r.phase == "dealer" then B.dealerPlay(r, s, rng) end
  return r, stake, risk, s
end

T.test("4,000 random rounds: stakes and credits add up, and the reserve always covers them", function()
  math.randomseed(21)
  local rng = Rng.fromSecret("rounds")
  -- fast shuffles for this test only; the real one has its own tests
  local fast = { shuffle = function(_, t)
    for i = #t, 2, -1 do local j = math.random(i); t[i], t[j] = t[j], t[i] end
    return t
  end }
  local s, seen, four = B.newShoe(rng), {}, 0
  for n = 1, 4000 do
    if B.needShuffle(s) then s = B.newShoe(fast) end
    local bets = {}
    for i = 1, math.random(1, 5) do bets[i] = math.random(1, 200) end
    local r, stake, risk = randomRound(s, fast, bets)
    for i, out in ipairs(B.results(r)) do
      T.eq(out.stake, stake[i])
      T.eq(out.credit, out.stake + out.won - out.lost)
      T.truthy(out.credit <= stake[i] + risk[i], "over the reserve")
      for _, h in ipairs(out.hands) do seen[h] = (seen[h] or 0) + 1 end
      if #out.hands == 4 then four = four + 1 end
    end
    if n % 50 == 0 then sleep(0) end
  end
  for _, k in ipairs({ "blackjack", "win", "push", "lose", "bust" }) do T.truthy((seen[k] or 0) > 50, k) end
  T.truthy(four > 0, "never reached four hands")
end, { timeout = 120 })

T.test("saving and loading after every step never changes a round", function()
  for seed = 1, 25 do
    local ends = {}
    for pass = 1, 2 do
      math.randomseed(seed)
      local rng = Rng.fromSecret("save" .. seed)
      local s = B.newShoe(rng)
      local r = randomRound(s, rng, { 10, 25, 7 }, pass == 2 and function(round, sh)
        local copy = textutils.unserialize(textutils.serialize({ round, sh }, { compact = true, allow_repetitions = true }))
        return copy[1], copy[2]
      end or nil)
      ends[pass] = B.results(r)
    end
    T.eq(ends[1], ends[2], "seed " .. seed)
    sleep(0)
  end
end, { timeout = 60 })

T.test("the dealer's results match the exact odds for standing on soft 17", function()
  -- Exact chances with an unlimited deck. Six decks are very close to that.
  local exact = {}
  local function go(sum, ace, p, first)
    local best = ace and sum + 10 <= 21 and sum + 10 or sum
    if best >= 17 and not first then
      local k = best > 21 and "bust" or best
      exact[k] = (exact[k] or 0) + p
      return
    end
    for rank = 1, 13 do
      local pts = math.min(10, rank)
      go(sum + pts, ace or pts == 1, p / 13, first == 1 and 2 or nil)
    end
  end
  go(0, false, 1, 1)
  T.near(exact.bust, 0.2816, 0.001) -- the well-known figure
  math.randomseed(17)
  local fast = { shuffle = function(_, t)
    for i = #t, 2, -1 do local j = math.random(i); t[i], t[j] = t[j], t[i] end
    return t
  end }
  local got, n, s = {}, 0, B.newShoe(fast)
  for i = 1, 24000 do
    if B.needShuffle(s) then s = B.newShoe(fast) end
    -- a made-up round with a standing 20, so the dealer always plays
    local r = { dealer = { s.cards[s.pos], s.cards[s.pos + 1] }, phase = "dealer",
      players = { { hands = { { cards = { 10, 23 }, bet = 1, done = true } } } } }
    s.pos = s.pos + 2
    B.dealerPlay(r, s, fast)
    local v = B.value(r.dealer)
    v = v > 21 and "bust" or v
    got[v], n = (got[v] or 0) + 1, n + 1
    if i % 500 == 0 then sleep(0) end
  end
  for k, p in pairs(exact) do T.near(got[k] / n, p, 0.013, tostring(k)) end
end, { timeout = 60 })

T.test("design: random rounds draw on every screen, and buttons never overlap or get too small", function()
  local V = require("casino.views.blackjack")
  local Theme = require("casino.themes.blackjack")
  local Screen = require("casino.lib.ui")
  local Pix = require("casino.lib.pix")
  local function fake(w, h)
    return setmetatable({ w = w, h = h, buttons = {}, canvas = Pix.canvas(w, h) }, { __index = Screen })
  end
  -- every card has to fit on its canvas, with room for its rank
  local realCard, drawn = Theme.card, 0
  Theme.card = function(c, x, y, card, size, part)
    T.truthy(x >= 1 and y >= 1 and x + size.w - 1 <= c.w and y + size.h - 1 <= c.h, "card off the screen")
    drawn = drawn + 1
    return realCard(c, x, y, card, size, part)
  end
  local ok, err = pcall(function()
    math.randomseed(9)
    local rng = Rng.fromSecret("draw")
    local s, modes = B.newShoe(rng), {}
    for n = 1, 60 do
      local bets = {}
      for i = 1, math.random(1, 5) do bets[i] = ({ 1, 250, 99999, 1000000 })[math.random(4)] end
      local function show(r)
        local results = r.phase == "done" and B.results(r)
        local now, hand = B.current(r)
        local st = { seat = 1, card = 123456, balance = 999999999999, min = 1, max = 1000000000, hint = "hint", chips = {},
          dealer = {}, seats = {}, stake = 5000000, window = 20, time = 9, dealerBJ = r.dealerBJ }
        for i, c in ipairs(r.dealer) do st.dealer[i] = (results or i ~= 2) and c end
        for i, p in ipairs(r.players) do
          local hands = {}
          for j, h in ipairs(p.hands) do
            hands[j] = { cards = h.cards, bet = h.bet, done = h.done, split = h.split, doubled = h.doubled,
              active = h == hand, outcome = results and results[i].hands[j] }
          end
          st.seats[i] = { hands = hands }
        end
        for i = 1, #r.players do
          st.hands = st.seats[i].hands
          st.mode = results and "result" or r.phase == "insurance" and "insurance" or r.players[i] == now and "play" or "wait"
          if results then st.won, st.lost, st.paid = results[i].won, results[i].lost, results[i].credit end
          st.insurance, st.options, st.wait = 500000, B.options(r), "Waiting"
          modes[st.mode] = true
          local screen = fake(V.SEAT_W, V.SEAT_H)
          V.seat(screen, st)
          local used = {}
          for _, b in ipairs(screen.buttons) do
            T.truthy(b.w >= 7 and b.h >= 3, b.id .. " is too small")
            for y = b.y, b.y + b.h - 1 do
              for x = b.x, b.x + b.w - 1 do
                T.truthy(x >= 1 and x <= V.SEAT_W and y >= 1 and y <= V.SEAT_H, b.id)
                T.eq(used[y * 100 + x], nil, b.id)
                used[y * 100 + x] = true
              end
            end
          end
        end
        V.display(fake(V.DISPLAY_W, V.DISPLAY_H), st)
      end
      if B.needShuffle(s) then s = B.newShoe(rng) end
      local r
      r = randomRound(s, rng, bets, function(round, sh) show(round) return round, sh end)
      show(r)
      sleep(0)
    end
    for _, m in ipairs({ "result", "play", "wait" }) do T.truthy(modes[m], m) end
  end)
  Theme.card = realCard
  if not ok then error(err, 0) end
  T.truthy(drawn > 500)
end, { timeout = 60 })

T.test("design: the block font is only used for text it can show", function()
  local V = require("casino.views.blackjack")
  local W = require("casino.table.widgets")
  local Screen = require("casino.lib.ui")
  local Pix = require("casino.lib.pix")
  local real, seen = W.title, 0
  W.title = function(c, x, y, w, text, ...)
    T.eq(tostring(text):find("[^%u%d !+%-]"), nil, "can't show: " .. tostring(text))
    seen = seen + 1
    return real(c, x, y, w, text, ...)
  end
  local ok, err = pcall(function()
    for _, bet in ipairs({ 0, 5, 999, 1000, 2500, 2502500, 999999999999 }) do
      local screen = setmetatable({ w = V.SEAT_W, h = V.SEAT_H, buttons = {}, canvas = Pix.canvas(V.SEAT_W, V.SEAT_H) },
        { __index = Screen })
      V.seat(screen, { seat = 1, mode = "bet", bet = bet, hint = "", chips = { 1, 5, 25, 100, 500 }, min = 1, max = 500 })
      if bet >= 1000 then
        local rows = {}
        for y = 10, 17 do rows[#rows + 1] = table.concat(screen.canvas.ch[y]) end
        T.contains(table.concat(rows, "\n"), W.money(bet))
      end
    end
  end)
  W.title = real
  if not ok then error(err, 0) end
  T.truthy(seen > 0)
end)
