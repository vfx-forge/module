const format = require("@mod/sequence/format")
const harness = require("@tests/harness")
const options = require("@mod/sequence/options")
const describe, test, expect = harness.describe, harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

const function dataOf(...: string): format.Data
  const groups = {}

  for _, name in { ... } do
    table.insert(groups, { name = name, kind = format.RIG, items = {}, keys = {}, start = 0 })
  end

  table.insert(groups, { name = "World", kind = format.WORLD, items = {}, keys = {}, start = 0 })

  return { groups = groups } :: any
end

const function raises(data: format.Data, given: any, needle: string)
  const ok, err = pcall(options.check, data, given)

  expect(ok).toBe(false)
  expect(string.find(tostring(err), needle, 1, true) ~= nil).toBe(true)
end

harness.suite(function()
  describe("a sequence's Play options", function()
    const data = dataOf("notk", "R6")
    const model = harness.make("Model")
    const track = harness.make("AnimationTrack")

    test("a rig the sequence lacks raises, and so does a rig entry without a model", function()
      raises(data, { rigs = { nope = { model = model } } }, "rigs.nope is not a rig in this sequence")
      raises(data, { rigs = { notk = {} } }, "rigs.notk has no model")
      raises(data, { rigs = { notk = { model = harness.make("Part") } } }, "rigs.notk.model takes a Model")
      raises(data, { rigs = { notk = { model = model, track = model } } }, "rigs.notk.track takes an")
    end)

    test("a table that knows every key passes, every rig group with an entry", function()
      const checked =
        options.check(data, { origin = CFrame.new(1, 2, 3), rigs = { R6 = { model = model, track = track } } })

      expect(checked.origin).toBe(CFrame.new(1, 2, 3))
      expect(checked.rigs.R6.model).toBe(model)
      expect(checked.rigs.R6.track).toBe(track)
      expect(checked.rigs.notk.model).toBe(nil)
      expect(checked.rigs.World).toBe(nil)
      expect(options.check(data, nil).rigs.notk.model).toBe(nil)
    end)

    test("animate takes a boolean and is true when left out", function()
      const left = options.check(data, { rigs = { notk = { model = model } } })
      const off = options.check(data, { rigs = { notk = { model = model, animate = false } } })

      expect(left.rigs.notk.animate).toBe(true)
      expect(left.rigs.R6.animate).toBe(true)
      expect(off.rigs.notk.animate).toBe(false)
      raises(data, { rigs = { notk = { model = model, animate = "no" } } }, "rigs.notk.animate takes a boolean")
    end)

    test("camera takes a boolean and is true when left out", function()
      expect(options.check(data, {}).camera).toBe(true)
      expect(options.check(data, { camera = false }).camera).toBe(false)
      raises(data, { camera = "off" }, "camera takes a boolean")
    end)

    test("an origin that is neither a CFrame nor an Instance raises", function()
      raises(data, { origin = Vector3.zero }, "origin takes a CFrame or an Instance")
      raises(data, 5, "Play takes a table of options")
    end)
  end)
end)
