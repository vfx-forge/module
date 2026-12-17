local harness = require("@tests/harness")
local timing_common = require("@mod/common/timing")
local test, expect = harness.test, harness.expect

local NAN = 0 / 0

harness.suite(function()
  harness.describe("timing.duration", function()
    test("keeps a positive finite duration", function()
      expect(timing_common.duration(2.5)).toBe(2.5)
    end)

    test("collapses nan, infinity and negatives to zero", function()
      expect(timing_common.duration(NAN)).toBe(0)
      expect(timing_common.duration(math.huge)).toBe(0)
      expect(timing_common.duration(-1)).toBe(0)
    end)
  end)

  harness.describe("timing.progress", function()
    test("is the clamped fraction of a positive duration", function()
      expect(timing_common.progress(1, 4)).toBe(0.25)
      expect(timing_common.progress(8, 4)).toBe(1)
      expect(timing_common.progress(-1, 4)).toBe(0)
    end)

    test("is one for a zero duration instead of nan", function()
      expect(timing_common.progress(0, 0)).toBe(1)
      expect(timing_common.progress(0.5, 0)).toBe(1)
    end)
  end)

  harness.describe("timing.done", function()
    test("a positive duration is done once elapsed reaches it", function()
      expect(timing_common.done(3.9, 4)).toBe(false)
      expect(timing_common.done(4, 4)).toBe(true)
    end)

    test("a zero duration is done once any time has passed", function()
      expect(timing_common.done(0, 0)).toBe(false)
      expect(timing_common.done(0.001, 0)).toBe(true)
    end)
  end)

  harness.describe("a constant run's timeline", function()
    test("repeats its cycle while it runs", function()
      expect(timing_common.cycled(0, 0.75)).toBe(0)
      expect(timing_common.cycled(0.5, 0.75)).toBe(0.5)
      expect(timing_common.cycled(0.75, 0.75)).toBe(0)
      expect(timing_common.cycled(2, 0.75)).toBe(0.5)
    end)

    test("switched off, plays the cycle out and then on past it", function()
      const last = timing_common.cycleEnd(1, 0.75)

      expect(last).toBe(1.5)
      expect(timing_common.cycled(1.25, 0.75, last)).toBe(0.5)
      expect(timing_common.cycled(1.5, 0.75, last)).toBe(0.75)
      expect(timing_common.cycled(1.75, 0.75, last)).toBe(1)
    end)

    test("a cycle that has just ended is the last, and the first is always played out", function()
      expect(timing_common.cycleEnd(1.5, 0.75)).toBe(1.5)
      expect(timing_common.cycleEnd(0, 0.75)).toBe(0.75)
      expect(timing_common.cycleEnd(0.1, 0.75)).toBe(0.75)
    end)

    test("a cycle of no length stands at its start, and switched off goes straight on", function()
      expect(timing_common.cycled(3, 0)).toBe(0)
      expect(timing_common.cycleEnd(3, 0)).toBe(3)
      expect(timing_common.cycled(3.5, 0, 3)).toBe(0.5)
    end)
  end)
end)
