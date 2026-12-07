const keys = require("@mod/sequence/keys")
const place = require("@mod/sequence/place")
const harness = require("@tests/harness")
const describe, test, expect = harness.describe, harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

const function near(a: CFrame, b: CFrame): boolean
  const offset = a:ToObjectSpace(b)

  return offset.Position.Magnitude < 1e-5
    and (offset.LookVector - CFrame.identity.LookVector).Magnitude < 1e-5
    and (offset.UpVector - CFrame.identity.UpVector).Magnitude < 1e-5
end

const function key(frame: number, value: CFrame): keys.key
  return { frame = frame, value = value, style = "Linear", direction = "In" }
end

harness.suite(function()
  describe("sequence placement", function()
    const home = CFrame.new(4, 0, -9) * CFrame.Angles(0, math.rad(60), 0)
    const toRoot = CFrame.new(0, 2.5, 0.25) * CFrame.Angles(0, math.rad(-10), 0)

    test("a world clip at frame 40 is placed from the root where the rig's keys have it at 40", function()
      const moves = { key(0, CFrame.identity), key(60, CFrame.new(10, 0, 0)) }
      const root = place.rootAt(home, toRoot, moves, 40)
      const offset = CFrame.new(1, -2, 3) * CFrame.Angles(0.3, 0.2, -0.4)

      expect(near(root, home * CFrame.new(40 / 6, 0, 0) * toRoot)).toBe(true)
      expect(near(keys.relative(root, keys.world(root, offset)), offset)).toBe(true)
    end)

    test("a World item is placed from the origin", function()
      const origin = CFrame.new(-30, 7, 12) * CFrame.Angles(0, math.rad(135), 0)
      const spot = place.spotOf(origin, toRoot:Inverse())

      expect(near(place.rootAt(spot, toRoot, nil, 40), origin)).toBe(true)
    end)

    test("a copy sits off its target as the effect sits off its carrier", function()
      const target = CFrame.new(8, 1, -2) * CFrame.Angles(0.1, 1.2, 0)
      const carrier = CFrame.new(-3, 5, 6) * CFrame.Angles(0, -0.7, 0.4)
      const offset = CFrame.new(0.5, 0, -1) * CFrame.Angles(0, 0, 0.9)

      expect(near(place.carried(target, carrier, carrier * offset), target * offset)).toBe(true)
    end)

    test("the origin is the given CFrame, an Instance read once, else the main rig's root, else none", function()
      const given = CFrame.new(1, 2, 3)
      const rig = harness.make("Model")
      const root = harness.make("Part", rig) :: Part
      const part = harness.make("Part") :: Part
      const attachment = harness.make("Attachment") :: Attachment

      root.Name = "HumanoidRootPart"
      root.CFrame = CFrame.new(5, 0, 5)
      part.CFrame = CFrame.new(-1, 4, 0)
      attachment.WorldCFrame = CFrame.new(0, 9, 9)

      expect(place.originOf(given, rig :: Model)).toBe(given)
      expect(place.originOf(rig)).toBe(root.CFrame)
      expect(place.originOf(part, rig :: Model)).toBe(part.CFrame)
      expect(place.originOf(attachment)).toBe(attachment.WorldCFrame)
      expect(place.originOf(nil, rig :: Model)).toBe(root.CFrame)
      expect(place.originOf(nil, nil)).toBe(nil)

      expect(function()
        place.originOf(harness.make("Folder") :: any)
      end).toThrow()

      expect(function()
        place.originOf(Vector3.zero :: any)
      end).toThrow()
    end)

    test("a rig's spot is the origin times its rest, and the main rig's root lands on the origin", function()
      const secondHome = CFrame.new(12, 0, 3) * CFrame.Angles(0, math.rad(-90), 0)
      const studio = place.rootAt(home, toRoot, nil, 0)
      const moved = CFrame.new(100, 20, -50) * CFrame.Angles(0, math.rad(30), 0)

      const mainSpot = place.spotOf(moved, place.restOf(studio, home))
      const secondSpot = place.spotOf(moved, place.restOf(studio, secondHome))

      expect(near(place.rootAt(mainSpot, toRoot, nil, 0), moved)).toBe(true)
      expect(near(secondSpot, moved * studio:Inverse() * secondHome)).toBe(true)
    end)

    test("a held copy fades by the longest lifetime in it, its own included", function()
      const lone = harness.make("ParticleEmitter") :: ParticleEmitter
      const folder = harness.make("Folder")
      const inner = harness.make("ParticleEmitter", folder) :: ParticleEmitter
      const long = harness.make("ParticleEmitter") :: ParticleEmitter

      lone.Lifetime = NumberRange.new(1, 3)
      inner.Lifetime = NumberRange.new(0.2, 2)
      long.Lifetime = NumberRange.new(5, 40)

      expect(place.fadeOf(lone)).toBe(3)
      expect(place.fadeOf(folder)).toBe(2)
      expect(place.fadeOf(long)).toBe(10)
      expect(place.fadeOf(harness.make("Folder"))).toBe(0.5)
    end)

    test("a held copy's fade follows the TimeScale its particles age at", function()
      const slow = harness.make("ParticleEmitter") :: ParticleEmitter
      const fast = harness.make("ParticleEmitter") :: ParticleEmitter
      const still = harness.make("ParticleEmitter") :: ParticleEmitter

      slow.Lifetime = NumberRange.new(1, 3)
      slow.TimeScale = 0.5
      fast.Lifetime = NumberRange.new(1, 4)
      fast.TimeScale = 2
      still.Lifetime = NumberRange.new(1, 4)
      still.TimeScale = 0

      expect(place.fadeOf(slow)).toBe(6)
      expect(place.fadeOf(fast)).toBe(2)
      expect(place.fadeOf(still)).toBe(0.5)

      slow.TimeScale = 0.1

      expect(place.fadeOf(slow)).toBe(place.FADE_MAX)
    end)
  end)
end)
