const ease = require("@mod/sequence/ease")
const keys = require("@mod/sequence/keys")
const harness = require("@tests/harness")
const test, expect = harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

const STYLES = {
  "Linear",
  "Sine",
  "Quad",
  "Cubic",
  "Quart",
  "Quint",
  "Exponential",
  "Circular",
  "Back",
  "Bounce",
  "Elastic",
}

const DIRECTIONS = { "In", "Out", "InOut" }

const function near(a: number, b: number): boolean
  return math.abs(a - b) < 1e-4
end

const function key(frame: number, x: number, style: string, direction: string): keys.key
  return { frame = frame, value = CFrame.new(x, 0, 0), style = style, direction = direction }
end

harness.suite(function()
  harness.describe("sequence keys", function()
    test("eases with the key it leaves", function()
      const list = { key(0, 0, "Quad", "In"), key(10, 8, "Linear", "In") }

      expect(ease.value("Quad", "In", 0.5)).toBe(0.25)
      expect(near(keys.at(list, 5).Position.X, 2)).toBe(true)
    end)

    test("Constant holds until the next key", function()
      const list = { key(0, 1, "Constant", "In"), key(10, 9, "Linear", "In") }

      expect(keys.at(list, 9.9).Position.X).toBe(1)
      expect(keys.at(list, 10).Position.X).toBe(9)
    end)

    test("clamps before the first and after the last", function()
      const list = { key(2, 1, "Linear", "In"), key(4, 3, "Linear", "In") }

      expect(keys.at(list, -5).Position.X).toBe(1)
      expect(keys.at(list, 99).Position.X).toBe(3)
    end)

    test("an empty list is nil", function()
      expect(keys.at({}, 3)).toBe(nil)
    end)

    test("relative and world are inverses", function()
      const root = CFrame.new(3, 4, 5) * CFrame.Angles(0.4, 1.1, -0.7)
      const world = CFrame.new(-2, 8, 1) * CFrame.Angles(0.2, -0.5, 0.9)
      const back = keys.world(root, keys.relative(root, world))

      expect((back.Position - world.Position).Magnitude < 1e-5).toBe(true)
      expect((back.LookVector - world.LookVector).Magnitude < 1e-5).toBe(true)
      expect((back.UpVector - world.UpVector).Magnitude < 1e-5).toBe(true)
    end)

    test("matches GetValue at the edges", function()
      for _, style in STYLES do
        for _, direction in DIRECTIONS do
          expect(near(ease.value(style, direction, 0), 0)).toBe(true)
          expect(near(ease.value(style, direction, 1), 1)).toBe(true)
        end
      end
    end)

    test("matches engine values inside the range", function()
      expect(near(ease.value("Back", "InOut", 0.25), -0.043849)).toBe(true)
      expect(near(ease.value("Back", "InOut", 0.75), 1.043849)).toBe(true)
      expect(near(ease.value("Elastic", "In", 0.5), -0.022097)).toBe(true)
      expect(near(ease.value("Elastic", "In", 0.75), 0.067650)).toBe(true)
      expect(near(ease.value("Elastic", "InOut", 0.25), -0.011049)).toBe(true)
      expect(near(ease.value("Elastic", "InOut", 0.75), 1.011049)).toBe(true)
      expect(near(ease.value("Bounce", "In", 0.25), 0.027344)).toBe(true)
      expect(near(ease.value("Bounce", "In", 0.75), 0.527344)).toBe(true)
      expect(near(ease.value("Bounce", "InOut", 0.25), 0.117188)).toBe(true)
      expect(near(ease.value("Bounce", "InOut", 0.75), 0.882812)).toBe(true)
      expect(near(ease.value("Circular", "In", 0.5), 0.133975)).toBe(true)
      expect(near(ease.value("Circular", "Out", 0.5), 0.866025)).toBe(true)
      expect(near(ease.value("Exponential", "In", 0.5), 0.03125)).toBe(true)
      expect(near(ease.value("Exponential", "Out", 0.5), 0.96875)).toBe(true)
    end)

    test("known curve values", function()
      expect(near(ease.value("Quad", "Out", 0.5), 0.75)).toBe(true)
      expect(near(ease.value("Cubic", "InOut", 0.25), 0.0625)).toBe(true)
      expect(near(ease.value("Sine", "InOut", 0.5), 0.5)).toBe(true)
      expect(near(ease.value("Back", "In", 0.5), -0.0876975)).toBe(true)
      expect(near(ease.value("Bounce", "Out", 0.5), 0.765625)).toBe(true)
      expect(near(ease.value("Elastic", "Out", 0.5), 1.022097)).toBe(true)
      expect(ease.value("Constant", "In", 0.99)).toBe(0)
      expect(ease.value("Constant", "In", 1)).toBe(1)
    end)
  end)
end)
