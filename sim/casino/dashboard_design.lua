-- The bank dashboard with sample data:  dashboard_design <shot> <page>
-- Shots: good, problems, huge, new. Monitor: "dash" (3x2 blocks or larger).
package.path = "/?.lua;" .. package.path
local Dash = require("casino.bank.dashboard")

local shot, page = ...
shot, page = shot or "good", tonumber(page) or 1
local screen = Dash.openScreen("dash")
if not screen:ready() then return end

local st = {
  totals = { house = 48250, reserved = 9400, cards = 17835, stakes = 615, holds = 0, sum = 66700, ok = true },
  tables = {
    { name = "Roulette 1", open = true, state = "online", playing = 240, profit = 3180 },
    { name = "Bubble Craps", open = true, state = "online", playing = 375, profit = -420 },
    { name = "Blackjack 1", open = false, state = "online", playing = 0, profit = 1265 },
  },
  atms = { { name = "ATM Lobby", state = "online", stock = { { item = "Diamond", count = 412 },
    { item = "Gold ingot", count = 1630 }, { item = "Iron ingot", count = 5120 } } } },
  computers = {
    { id = "2", name = "ATM Lobby", state = "online" }, { id = "3", name = "Roulette", state = "online" },
    { id = "4", name = "Craps", state = "online" }, { id = "5", name = "Blackjack", state = "online" },
  },
  alerts = {},
}
local points = { 41000, 41800, 41500, 42600, 43900, 43200, 44100, 45800, 45300, 46900, 46100, 47400, 47900, 47600, 48250 }

if shot == "problems" then
  st.tables[2].state, st.computers[3].state = "offline", "offline"
  st.totals.reserved = 44900
  st.alerts = { { bad = true, text = "Craps is offline with money in play" },
    { bad = false, text = "House funds are almost all in use" },
    { bad = false, text = "Roulette: seat 2's screen is missing" } }
elseif shot == "huge" then
  st.totals = { house = 999999999999, reserved = 899999999999, cards = 999999999999, stakes = 999999999999,
    holds = 999999999999, sum = 3999999999996, ok = false }
  st.alerts = { { bad = true, text = "BOOKS DON'T BALANCE" } }
  st.tables[1].name = "A very long table name 1"
  st.tables[1].profit, st.tables[1].playing = -999999999999, 999999999999
elseif shot == "new" then
  st = { totals = { house = 0, reserved = 0, cards = 0, stakes = 0, holds = 0, sum = 0, ok = true },
    tables = {}, atms = {}, computers = {}, alerts = { { bad = true, text = "No house funds: bets are refused" } } }
  points = {}
end
Dash.draw(screen, st, points, page)
screen:flush()
