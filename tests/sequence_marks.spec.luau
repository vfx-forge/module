local harness = require("@tests/harness")
local marks = require("@mod/sequence/marks")
local test, expect = harness.test, harness.expect

harness.suite(function()
  harness.describe("sequence marks", function()
    test("fires a mark on the frame it is reached", function()
      expect(marks.crossed({ 5 }, 4, 5, false)).toEqual({ 1 })
      expect(marks.crossed({ 5 }, 5, 6, false)).toEqual({})
    end)

    test("the first step includes its own frame", function()
      expect(marks.crossed({ 0 }, 0, 0.5, true)).toEqual({ 1 })
      expect(marks.crossed({ 0 }, 0, 0.5, false)).toEqual({})
    end)

    test("a backward move fires nothing", function()
      expect(marks.crossed({ 5 }, 6, 4, false)).toEqual({})
      expect(marks.crossed({ 5 }, 6, 4, true)).toEqual({})
    end)

    test("two marks on one frame both fire", function()
      expect(marks.crossed({ 3, 5, 5, 9 }, 4, 5, false)).toEqual({ 2, 3 })
    end)
  end)
end)
