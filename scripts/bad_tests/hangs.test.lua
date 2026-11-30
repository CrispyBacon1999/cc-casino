local T = ccunit
T.test("passes", function() T.eq(1, 1) end)
T.test("never finishes", function() while true do os.pullEvent("never") end end, { timeout = 600 })
