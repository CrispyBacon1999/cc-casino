local T = ccunit
T.test("passes", function() T.eq(1, 1) end)
T.test("fails", function() T.eq(1, 2) end)
