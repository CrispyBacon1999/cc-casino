local T = ccunit
T.test("passes", function() T.eq(1, 1) end)
T.test("turns the computer off", function() os.shutdown() end)
T.test("never runs", function() T.eq(1, 1) end)
