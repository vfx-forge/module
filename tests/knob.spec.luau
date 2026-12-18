local knob = require("@mod/knob")
local harness = require("@tests/harness")
local test, expect = harness.test, harness.expect
local Vector3 = harness.datatypes.Vector3
local NumberRange = harness.datatypes.NumberRange

harness.suite(function()
  harness.describe("knob.clamp", function()
    test("a number clamps between number bounds", function()
      expect(knob.clamp(5, 0, 2)).toBe(2)
      expect(knob.clamp(-1, 0, nil)).toBe(0)
      expect(knob.clamp(1, nil, nil)).toBe(1)
    end)

    test("a number bound applies to both ends of a range", function()
      local r = knob.clamp(NumberRange.new(-1, 9), 0, 5)

      expect(r.Min).toBe(0)
      expect(r.Max).toBe(5)
    end)

    test("a range bound applies fieldwise", function()
      local r = knob.clamp(NumberRange.new(-1, 9), NumberRange.new(0, 1), NumberRange.new(4, 5))

      expect(r.Min).toBe(0)
      expect(r.Max).toBe(5)
    end)

    test("a vector clamps per component against a number", function()
      local v = knob.clamp(Vector3.new(-1, 0.5, 9), 0, 1)

      expect(v.X).toBe(0)
      expect(v.Y).toBe(0.5)
      expect(v.Z).toBe(1)
    end)

    test("a vector clamps fieldwise against a vector", function()
      local v = knob.clamp(Vector3.new(-1, 5, 9), Vector3.new(0, 0, 0), Vector3.new(1, 2, 3))

      expect(v.X).toBe(0)
      expect(v.Y).toBe(2)
      expect(v.Z).toBe(3)
    end)

    test("an unordered value is returned as it is", function()
      expect(knob.clamp("abc", 0, 1)).toBe("abc")
      expect(knob.ordered("abc")).toBe(false)
      expect(knob.ordered(true)).toBe(false)
      expect(knob.ordered(1)).toBe(true)
      expect(knob.ordered(NumberRange.new(0, 1))).toBe(true)
      expect(knob.ordered(Vector3.new(0, 0, 0))).toBe(true)
    end)
  end)
end)
