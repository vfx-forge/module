const value = require("@mod/value")
const codec = require("@mod/modifier_codec")
const frame = require("@mod/modifier_frame")
const harness = require("@tests/harness")
const effects = require("@srv/effects")
const registry = require("@mod/registry")
const scheduler = require("@mod/scheduler")
const fake_model = require("@tests/fake_model")
const spin = require("@vfx/spin")
const test, expect = harness.test, harness.expect

frame.configure(harness.fakeEncoding, harness.fakeCompression)

const FRAME = 1 / 32

-- a spin model whose Scale rises a thousandth over half a second, holds, then
-- falls back over the last half second of a two second spin
const function model(): Model
  registry.clear()
  registry.configure({ query = harness.query })
  harness.reset()
  effects.init({ setup = true } :: any)
  registry.register(spin)

  const m = harness.make("Model", harness.make("Folder")) :: Model
  const rise = { kind = "tween", chain = false, start = value.lit(1), finish = value.lit(1.001), duration = 0.5 }
  const fall = { kind = "tween", chain = true, finish = value.lit(1), share = 0.25 }

  harness.make("Part", m)

  m:SetAttribute("SpinDuration", 2)
  m:SetAttribute("ResetOnFinish", false)
  m:AddTag("ForgeModifiers")
  m:SetAttribute("ForgeAttrMods_Scale", frame.frame(codec.encode({ lanes = { start = { rise }, ["end"] = { fall } } })))

  return m
end

harness.suite(function()
  harness.describe("a spin model's ScaleTo calls", function()
    -- ScaleTo rescales everything in the model, so the spin calls it only on a
    -- frame its scale moves, however little, and never twice with one scale
    test("one per frame the Scale moves, none while it holds", function()
      const m = model()
      const calls = {}
      const perFrame = {}

      fake_model.calls[m] = calls
      fake_model.scale[m] = nil

      effects.emit(0, m)

      for i = 1, 80 do
        const before = #calls

        scheduler.frame(FRAME)
        perFrame[i] = #calls - before
      end

      effects.deinit()
      fake_model.calls[m] = nil

      local repeated, rising, holding = 0, 0, 0

      for i = 2, #calls do
        if calls[i] == calls[i - 1] then
          repeated += 1
        end
      end

      for i = 1, 14 do
        rising += perFrame[i]
      end

      for i = 19, 46 do
        holding += perFrame[i]
      end

      expect(repeated).toBe(0)
      expect(rising).toBe(14)
      expect(holding).toBe(0)
    end)
  end)
end)
