-- Blackjack rules only: no screens, money or network.
-- 6 decks; the dealer stands on all 17s and checks for blackjack; blackjack
-- pays 3:2, rounded down. Double on any two cards (also after a split), split
-- up to 4 hands, split aces get one card each, insurance, no surrender.
--
-- The shoe and the round are plain tables, so the table can save them after
-- every step and carry on after a restart.
--   card   1 to 52: ace to king of each suit in turn
--   shoe   { cards = {...}, pos = next card }
--   round  { dealer = {up, hole, ...}, players, phase, turn, dealerBJ }
--   phase  "insurance" -> "play" -> "dealer" -> "done" (some can be skipped)
local B = {}

B.DECKS = 6
B.CUT = 0.75 -- shuffle between rounds once this much of the shoe is used
B.MAX_HANDS = 4
B.MAX_SEATS = 5

---------------------------------------------------------------- cards

local RANKS = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" }
B.SUITS = { "spade", "heart", "club", "diamond" }

function B.rank(card) return (card - 1) % 13 + 1 end
function B.suit(card) return B.SUITS[math.floor((card - 1) / 13) + 1] end
function B.label(card) return RANKS[B.rank(card)] end
function B.points(card) return math.min(10, B.rank(card)) end -- an ace is 1 here

-- best total, and whether it counts an ace as 11
function B.value(cards)
  local sum, ace = 0, false
  for _, c in ipairs(cards) do
    local p = B.points(c)
    sum = sum + p
    ace = ace or p == 1
  end
  if ace and sum + 10 <= 21 then return sum + 10, true end
  return sum, false
end

local function natural(cards) return #cards == 2 and B.value(cards) == 21 end
function B.isBlackjack(hand) return not hand.split and natural(hand.cards) end

---------------------------------------------------------------- shoe

function B.newShoe(rng)
  local cards = {}
  for _ = 1, B.DECKS do
    for c = 1, 52 do cards[#cards + 1] = c end
  end
  return { cards = rng:shuffle(cards), pos = 1 }
end

function B.needShuffle(shoe) return shoe.pos - 1 >= #shoe.cards * B.CUT end

-- Take the next card. If a very long round empties the shoe, shuffle every
-- card that isn't on the table and carry on.
local function draw(shoe, round, rng)
  if shoe.pos > #shoe.cards then
    local out = {}
    local function count(cards) for _, c in ipairs(cards) do out[c] = (out[c] or 0) + 1 end end
    count(round.dealer)
    for _, p in ipairs(round.players) do
      for _, h in ipairs(p.hands) do count(h.cards) end
    end
    local cards = {}
    for c = 1, 52 do
      for _ = 1, B.DECKS - (out[c] or 0) do cards[#cards + 1] = c end
    end
    shoe.cards, shoe.pos = rng:shuffle(cards), 1
  end
  local c = shoe.cards[shoe.pos]
  shoe.pos = shoe.pos + 1
  return c
end

---------------------------------------------------------------- rounds

-- go to the first hand that still needs a decision, in seat order
local function advance(round)
  round.turn = nil
  for i, p in ipairs(round.players) do
    for j, h in ipairs(p.hands) do
      if not h.done then
        round.turn = { player = i, hand = j }
        return
      end
    end
  end
  round.phase = "dealer"
end

-- the dealer checks the hole card; blackjack ends the round at once
local function peek(round)
  if natural(round.dealer) then
    round.dealerBJ = true
    round.turn = nil
    round.phase = "done"
  else
    round.phase = "play"
    advance(round)
  end
end

-- bets: list of { seat, acct, bet }, one for each player
function B.deal(shoe, bets, rng)
  local round = { dealer = {}, players = {} }
  for i, b in ipairs(bets) do
    round.players[i] = { seat = b.seat, acct = b.acct, num = b.num, bet = b.bet, hands = { { cards = {}, bet = b.bet } } }
  end
  table.sort(round.players, function(a, b) return a.seat < b.seat end)
  for _ = 1, 2 do
    for _, p in ipairs(round.players) do
      local cards = p.hands[1].cards
      cards[#cards + 1] = draw(shoe, round, rng)
    end
    round.dealer[#round.dealer + 1] = draw(shoe, round, rng)
  end
  for _, p in ipairs(round.players) do
    if natural(p.hands[1].cards) then p.hands[1].done = true end
  end
  if B.rank(round.dealer[1]) == 1 then
    round.phase = "insurance"
  else
    peek(round) -- only a 10, J, Q or K can turn out to be blackjack
  end
  return round
end

-- Insurance costs half the bet, rounded down, so a bet of 1 can't have it.
function B.insuranceCost(player) return math.floor(player.bet / 2) end

-- Record a player's answer. `take` means the bank has approved the cost.
function B.insure(round, i, take)
  assert(round.phase == "insurance", "insurance isn't open")
  local p = round.players[i]
  assert(p.insurance == nil, "already answered")
  p.insurance = take and B.insuranceCost(p) or 0
end

function B.insuranceDone(round)
  for _, p in ipairs(round.players) do
    if p.insurance == nil then return false end
  end
  return true
end

-- after everyone has answered; anyone who hasn't goes without insurance
function B.closeInsurance(round)
  assert(round.phase == "insurance", "insurance isn't open")
  for _, p in ipairs(round.players) do p.insurance = p.insurance or 0 end
  peek(round)
end

function B.current(round)
  if round.phase ~= "play" or not round.turn then return nil end
  local p = round.players[round.turn.player]
  return p, p.hands[round.turn.hand]
end

-- What the current hand can do: { hit, stand, double, split }, or nil if it's
-- nobody's turn. double and split cost another bet the size of this hand's.
function B.options(round)
  local p, h = B.current(round)
  if not p then return nil end
  local two = #h.cards == 2
  return { hit = true, stand = true, double = two, cost = h.bet,
    split = two and #p.hands < B.MAX_HANDS and B.points(h.cards[1]) == B.points(h.cards[2]) }
end

-- 21 stands by itself, and a bust is over
local function check(h)
  if B.value(h.cards) >= 21 then h.done = true end
end

-- Play one decision for the current hand. The bank must already have
-- approved the cost of a double or split: the next card depends on it.
function B.act(round, shoe, rng, action)
  local opts = assert(B.options(round), "it's nobody's turn")
  assert(opts[action], "that isn't allowed now")
  local p, h = B.current(round)
  if action == "hit" then
    h.cards[#h.cards + 1] = draw(shoe, round, rng)
    check(h)
  elseif action == "stand" then
    h.done = true
  elseif action == "double" then
    h.bet = h.bet * 2
    h.doubled, h.done = true, true
    h.cards[#h.cards + 1] = draw(shoe, round, rng)
  elseif action == "split" then
    local aces = B.points(h.cards[1]) == 1
    local new = { cards = { table.remove(h.cards) }, bet = h.bet, split = true }
    h.split = true
    table.insert(p.hands, round.turn.hand + 1, new)
    for _, x in ipairs({ h, new }) do
      x.cards[2] = draw(shoe, round, rng)
      if aces then x.done = true else check(x) end
    end
  end
  advance(round)
end

-- The dealer plays out in one step, so it's all saved before any of it is
-- shown. The dealer only draws if some hand is still waiting on the result.
function B.dealerPlay(round, shoe, rng)
  assert(round.phase == "dealer", "it isn't the dealer's turn")
  local waiting = false
  for _, p in ipairs(round.players) do
    for _, h in ipairs(p.hands) do
      if B.value(h.cards) <= 21 and not B.isBlackjack(h) then waiting = true end
    end
  end
  while waiting and B.value(round.dealer) < 17 do
    round.dealer[#round.dealer + 1] = draw(shoe, round, rng)
  end
  round.phase = "done"
end

---------------------------------------------------------------- money

-- one finished hand: its outcome and what it wins (0 unless it wins)
local function judge(round, h)
  local v = B.value(h.cards)
  local bj = B.isBlackjack(h)
  if round.dealerBJ then return bj and "push" or "lose", 0 end
  if bj then return "blackjack", math.floor(h.bet * 3 / 2) end
  if v > 21 then return "bust", 0 end
  local d = B.value(round.dealer)
  if d > 21 or v > d then return "win", h.bet end
  return v == d and "push" or "lose", 0
end

-- Results for a finished round, one for each player, in order:
--   seat, acct, stake (everything they bet), credit (total paid back),
--   won, lost, hands (an outcome for each hand), insurance ("win" or "lose")
function B.results(round)
  assert(round.phase == "done", "the round isn't finished")
  local out = {}
  for i, p in ipairs(round.players) do
    local r = { seat = p.seat, acct = p.acct, stake = 0, credit = 0, won = 0, lost = 0, hands = {} }
    for j, h in ipairs(p.hands) do
      local what, win = judge(round, h)
      r.hands[j] = what
      r.stake = r.stake + h.bet
      if what == "lose" or what == "bust" then
        r.lost = r.lost + h.bet
      else
        r.credit = r.credit + h.bet + win
        r.won = r.won + win
      end
    end
    local ins = p.insurance or 0
    if ins > 0 then
      r.stake = r.stake + ins
      r.insurance = round.dealerBJ and "win" or "lose"
      if round.dealerBJ then
        r.credit = r.credit + ins * 3
        r.won = r.won + ins * 2
      else
        r.lost = r.lost + ins
      end
    end
    out[i] = r
  end
  return out
end

-- House funds to reserve when each of these is bet. Added up, they always
-- cover the most the player can win:
--   the bet       blackjack pays 3:2
--   double/split  wins 1:1 on the extra bet
--   insurance     nothing more: it only wins when the dealer has blackjack.
--                 Then the bet loses, or pushes if the player has blackjack
--                 too, and that bet's 3:2 reserve is already enough.
function B.risk(what, amount)
  if what == "bet" then return math.floor(amount * 3 / 2) end
  if what == "double" or what == "split" then return amount end
  if what == "insurance" then return 0 end
  error("unknown bet: " .. tostring(what))
end

return B
