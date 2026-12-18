-- the harness installs NumberRange, Vector2 and Color3 as globals, so it is required before rows
const harness = require("@tests/harness")
const rows = require("@mod/lightning/rows")
const curves = require("@mod/curves")
const describe, test, expect = harness.describe, harness.test, harness.expect

const Color3 = harness.datatypes.Color3
const Vector2 = harness.datatypes.Vector2
const NumberRange = harness.datatypes.NumberRange

const EXPECTED = {
  EmitDelay = { label = "Delay", default = 0, unit = "seconds" },
  EmitDuration = { label = "Duration", default = 0, unit = "seconds" },
  Count = { label = "Count", default = 1, mod = true },
  Enabled = { label = "Enabled", default = false },
  Continuous = { label = "Continuous", default = false },
  Rate = { label = "Rate", default = 5, unit = "perSecond" },
  Target = { label = "Target", default = "End" },
  EndPoint = { label = "End point" },
  Path = { label = "Curve" },
  Length = { label = "Length", default = 20, unit = "studs", mod = true },
  Spread = { label = "Spread", default = Vector2.zero, mod = true },
  Reach = { label = "Reach", default = 30, unit = "studs", mod = true },
  Shape = { label = "Shape", default = "None" },
  EmissionDirection = { label = "Side", default = "Top" },
  ShapeStyle = { label = "Style", default = "Volume" },
  ShapePartial = { label = "Partial", default = 1 },
  ShapeFace = { label = "Face", default = "Outward" },
  StartOffset = { label = "Start", unit = "studs", mod = true },
  EndOffset = { label = "End", unit = "studs", mod = true },
  Jagged = { label = "Jagged", default = 0.1, mod = true },
  Detail = { label = "Detail", default = 16, mod = true },
  Motion = { label = "Mode", default = "Jitter" },
  Jitter = { label = "Jitter", default = 15, unit = "perSecond", mod = true },
  FlowSpeed = { label = "Speed", default = 1, unit = "perSecond", mod = true },
  Forks = { label = "Amount", default = 3, mod = true },
  ForkLength = { label = "Length", default = 0.3, mod = true },
  Latch = { label = "Latch", default = 0, unit = "studs", mod = true },
  Style = { label = "Style", default = "Tube" },
  Width = { label = "Width", default = 0.7, unit = "studs", mod = true },
  Taper = { label = "Taper", default = 0, mod = true },
  Gradient = { label = "Color", mod = true },
  Heat = { label = "Heat", default = 0.8, mod = true },
  GradientRestart = { label = "Restart on forks", default = true },
  Glow = { label = "Strength", default = 1, mod = true },
  Light = { label = "Brightness", default = 0, mod = true },
  LightColor = { label = "Color", default = Color3.new(1, 1, 1), mod = true },
  Appear = { label = "Mode", default = "Strike" },
  AppearTime = { label = "Time", default = NumberRange.new(0.06, 0.1), unit = "seconds" },
  AppearCurve = { label = "Curve", default = curves.PRESETS.linear },
  Hold = { label = "Time", default = NumberRange.new(0.2, 0.3), unit = "seconds" },
  Restrikes = { label = "Restrikes", default = 1, mod = true },
  Disappear = { label = "Mode", default = "Thin" },
  DisappearTime = { label = "Time", default = 0.25, unit = "seconds", mod = true },
  DisappearCurve = { label = "Curve", default = curves.PRESETS.easeIn },
  ImpactFacing = { label = "Facing", default = "Surface" },
}

type recorder = { default: any, calls: { [string]: { any } } }

-- what each row was declared with, read off its knob by the builder method that set it
const function calls(row: any): { [string]: { any } }
  const out = {}

  const function put(name: string, value: any)
    if value ~= nil then
      out[name] = { value }
    end
  end

  put("label", row.title)
  put("hint", row.details)
  put("unit", row.units)
  put("min", row.lower)
  put("max", row.upper)
  put("options", row.choices)
  put("curve", row.preset)
  put("hidden", row.hiddenRule)
  put("instance", row.classes)

  if row.isMod then
    out.mod = {}
  end

  if row.isSlider then
    out.slider = {}
  end

  if row.isWhole then
    out.whole = {}
  end

  return out
end

const function params(): { [string]: recorder }
  const out = {}

  for name, row in rows.attributes do
    out[name] = { default = row.default, calls = calls(row) }
  end

  return out
end

harness.suite(function()
  describe("lightning rows", function()
    test("every row exists with its default and label", function()
      const attributes = params()
      local count = 0

      for name, want in EXPECTED do
        const knob = attributes[name]

        expect(knob ~= nil).toBe(true)
        expect(want.default == nil or knob.default == want.default).toBe(true)
        expect(knob.calls.label[1]).toBe(want.label)
      end

      for _ in attributes do
        count += 1
      end

      for _ in EXPECTED do
        count -= 1
      end

      expect(count).toBe(0)
    end)

    test("Color starts as a ColorSequence of one white", function()
      const default = params().Gradient.default
      const points = default.Keypoints
      const white = Color3.new(1, 1, 1)

      expect(typeof(default)).toBe("ColorSequence")
      expect(points[1].Value == white and points[#points].Value == white).toBe(true)
    end)

    test("a bolt draws a glow outside Tube while Glow is above 0 or animated", function()
      expect(rows.glowing("Glow", { value = 1, animated = false })).toBe(true)
      expect(rows.glowing("Segments", { value = 0.5, animated = false })).toBe(true)
      expect(rows.glowing("Segments", { value = 0, animated = true })).toBe(true)
      expect(rows.glowing("Glow", { value = 0, animated = false })).toBe(false)
      expect(rows.glowing("Tube", { value = 1, animated = false })).toBe(false)
      expect(rows.glowing("Tube", { value = 0, animated = true })).toBe(false)
    end)

    test("choice rows offer their modes and curves start at their preset", function()
      const attributes = params()

      expect(attributes.Target.calls.options[1]).toEqual({ "Direction", "End", "Ground" })
      expect(attributes.Style.calls.options[1]).toEqual({ "Tube", "Glow", "Segments" })
      expect(attributes.Motion.calls.options[1]).toEqual({ "Jitter", "Flow" })
      expect(attributes.Appear.calls.options[1]).toEqual({ "Instant", "Grow", "Strike" })
      expect(attributes.Disappear.calls.options[1]).toEqual({ "Thin", "Fade", "Retract", "Recoil" })
      expect(attributes.ImpactFacing.calls.options[1]).toEqual({ "Surface", "Bolt", "Upright" })
      expect(attributes.AppearCurve.calls.curve[1]).toBe("linear")
      expect(attributes.DisappearCurve.calls.curve[1]).toBe("easeIn")
    end)

    test("bounded rows keep their floors and ceilings", function()
      const attributes = params()

      expect(attributes.Count.calls.min[1]).toBe(1)
      expect(attributes.Reach.calls.min[1]).toBe(1)
      expect(attributes.Detail.calls.min[1]).toBe(2)
      expect(attributes.Detail.calls.max[1]).toBe(32)
      expect(attributes.Forks.calls.max[1]).toBe(8)
      expect(attributes.Jagged.calls.max[1]).toBe(0.5)
      expect(attributes.ForkLength.calls.min[1]).toBe(0.05)
      expect(attributes.Latch.calls.min[1]).toBe(0)

      for _, name in { "Jagged", "ForkLength", "Taper", "Heat", "Glow" } do
        expect(attributes[name].calls.slider ~= nil).toBe(true)
      end
    end)
  end)
end)
