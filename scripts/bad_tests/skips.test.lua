local T = ccunit
T.test("passes", function() T.eq(1, 1) end)
T.test("is skipped", function() T.skip("on purpose") end)
