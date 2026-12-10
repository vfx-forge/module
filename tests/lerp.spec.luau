local lerp = require("@mod/lerp")
local harness = require("@tests/harness")
local value_curve = require("@mod/value_curve")
local test, expect = harness.test, harness.expect
local Color3 = harness.datatypes.Color3
local Vector3 = harness.datatypes.Vector3
local NumberRange = harness.datatypes.NumberRange

harness.suite(function()
  harness.describe("lerp.any over two kinds", function()
    test("a range blends to a number as to the range whose ends agree", function()
      const out = lerp.any(NumberRange.new(4, 8), 0, 0.5)

      expect(typeof(out)).toBe("NumberRange")
      expect(out.Min).toBe(2)
      expect(out.Max).toBe(4)
    end)

    test("a number blends to a range as from the range whose ends agree", function()
      const out = lerp.any(2, NumberRange.new(4, 8), 0.5)

      expect(typeof(out)).toBe("NumberRange")
      expect(out.Min).toBe(3)
      expect(out.Max).toBe(5)
    end)

    test("a pair with no blend holds its first value at every alpha", function()
      const curve = value_curve.flat(1, 1)
      const pairs = {
        { 1, Vector3.new(1, 2, 3) },
        { 1, Color3.new(1, 0, 0) },
        { 1, curve },
        { 1, nil },
        { Vector3.new(1, 2, 3), 1 },
        { Color3.new(1, 0, 0), 1 },
        { Color3.new(1, 0, 0), Vector3.new(1, 2, 3) },
        { NumberRange.new(1, 2), Vector3.new(1, 2, 3) },
        { curve, 1 },
        { curve, { 1 } },
      }

      for _, pair in pairs do
        for _, t in { 0, 0.5, 1 } do
          expect(lerp.any(pair[1], pair[2], t)).toBe(pair[1])
        end
      end
    end)

    test("a value with no blend of its own still switches halfway", function()
      expect(lerp.any(false, true, 0.25)).toBe(false)
      expect(lerp.any(false, true, 0.75)).toBe(true)
      expect(lerp.any("a", 1, 0.75)).toBe(1)
    end)
  end)
end)
