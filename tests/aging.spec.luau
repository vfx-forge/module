local rebirth = require("@mod/rebirth")
local harness = require("@tests/harness")
local particle_motion = require("@mod/particle_motion")

local aging_common = require("@mod/common/aging")

local test, expect = harness.test, harness.expect
local CFrame = harness.datatypes.CFrame
local Color3 = harness.datatypes.Color3
local Vector2 = harness.datatypes.Vector2
local Vector3 = harness.datatypes.Vector3
local NumberRange = harness.datatypes.NumberRange

const EPSILON = 1e-6

local function near(a: number, b: number, epsilon: number?): boolean
  return math.abs(a - b) < (epsilon or EPSILON)
end

local function close(a: vector, b: vector, epsilon: number?): boolean
  return vector.magnitude(a - b) < (epsilon or EPSILON)
end

local function blend(a: number, b: number, t: number): number
  return a + (b - a) * t
end

local function distance(a: number, b: number): number
  return math.abs(a - b)
end

local function points(list: { { number } }): { aging_common.Point }
  local out = {}

  for i, p in list do
    out[i] = { time = p[1], value = p[2], envelope = p[3] or 0 }
  end

  return out
end

-- the value a list of points holds at `t`, as the engine reads a sequence
local function valueAt(list: { aging_common.Point }, t: number): number
  for i = 2, #list do
    local a, b = list[i - 1], list[i]

    if t <= b.time then
      local span = b.time - a.time

      return if span > 0 then blend(a.value, b.value, (t - a.time) / span) else b.value
    end
  end

  return list[#list].value
end

-- an emitter on a part, as the engine would emit it from the part's box
local function emitter(rate: number?)
  local part = harness.make("Part") :: any
  local obj = harness.make("ParticleEmitter", part) :: any

  part.CFrame = CFrame.new(10, 2, -4) * CFrame.fromOrientation(0.3, 1.2, 0)
  part.Size = Vector3.new(4, 1, 2)

  obj.Enabled = rate ~= nil
  obj.Rate = rate or 0
  obj.Lifetime = NumberRange.new(1, 3)
  obj.Speed = NumberRange.new(5, 10)
  obj.Rotation = NumberRange.new(-90, 90)
  obj.RotSpeed = NumberRange.new(-30, 30)
  obj.SpreadAngle = Vector2.new(25, 40)

  return obj
end

local function runFrames(ages: rebirth.Ages, frames: number, dt: number)
  for _ = 1, frames do
    ages.flow(dt)
  end
end

harness.suite(function()
  harness.describe("aging_common.motion", function()
    test("with no drag follows the closed form under acceleration", function()
      local position, velocity =
        aging_common.motion(vector.zero, vector.create(0, 10, 0), vector.create(0, -20, 0), vector.zero, 0, 1.5)

      expect(close(position, vector.create(0, 10 * 1.5 - 10 * 1.5 * 1.5, 0))).ok()
      expect(close(velocity, vector.create(0, 10 - 30, 0))).ok()
    end)

    test("halves the velocity every 1 / Drag seconds", function()
      local _, velocity = aging_common.motion(vector.zero, vector.create(20, 0, 0), vector.zero, vector.zero, 2, 0.5)

      expect(close(velocity, vector.create(10, 0, 0))).ok()
    end)

    test("matches what Studio measured for drag alone and drag with acceleration", function()
      -- measured 2026-12-05: Speed 20 for 2 s at Drag 1 and 2, and an
      -- Acceleration of 20 at Drag 1, read back from captured pixels
      local one = aging_common.motion(vector.zero, vector.create(20, 0, 0), vector.zero, vector.zero, 1, 2)
      local two = aging_common.motion(vector.zero, vector.create(20, 0, 0), vector.zero, vector.zero, 2, 2)
      local pushed = aging_common.motion(vector.zero, vector.zero, vector.create(20, 0, 0), vector.zero, 1, 2)

      expect(near(one.x, 21.66, 0.15)).ok()
      expect(near(two.x, 13.65, 0.15)).ok()
      expect(near(pushed.x, 26.45, 0.15)).ok()
    end)

    test("runs on from where it stood as if it had never stopped", function()
      local v0, a, wind = vector.create(3, 8, -2), vector.create(0, -12, 4), vector.create(1, 0, 0)
      local p1, v1 = aging_common.motion(vector.zero, v0, a, wind, 1.7, 0.4)
      local p2, v2 = aging_common.motion(p1, v1, a, wind, 1.7, 0.9)
      local p3, v3 = aging_common.motion(vector.zero, v0, a, wind, 1.7, 1.3)

      expect(close(p2, p3)).ok()
      expect(close(v2, v3)).ok()
    end)

    test("agrees with the stepped motion forge meshes play", function()
      local v0, a, wind = vector.create(6, 14, 0), vector.create(0, -30, 0), vector.create(2, 0, 1)
      local position, velocity = vector.zero, v0

      for _ = 1, 4000 do
        position, velocity = particle_motion.step(position, velocity, a, 3, wind, 1 / 4000)
      end

      local p, v = aging_common.motion(vector.zero, v0, a, wind, 3, 1)

      expect(close(p, position, 1e-2)).ok()
      expect(close(v, velocity, 1e-2)).ok()
    end)
  end)

  harness.describe("aging_common.shift", function()
    test("from 0 keeps the sequence as it is", function()
      local list = points({ { 0, 1 }, { 0.3, 4 }, { 1, 2 } })
      local shifted = aging_common.shift(list, 0, 0, blend, distance)

      for _, t in { 0, 0.15, 0.3, 0.6, 1 } do
        expect(near(valueAt(shifted, t), valueAt(list, t))).ok()
      end
    end)

    test("plays the rest of the sequence over the rest of the life", function()
      local list = points({ { 0, 0 }, { 0.25, 8 }, { 0.5, 2 }, { 1, 6 } })

      for _, from in { 0.1, 0.25, 0.4, 0.75 } do
        local shifted = aging_common.shift(list, from, 0, blend, distance)

        expect(shifted[1].time).toBe(0)
        expect(shifted[#shifted].time).toBe(1)

        for _, t in { 0, 0.2, 0.5, 0.9, 1 } do
          expect(near(valueAt(shifted, t), valueAt(list, from + t * (1 - from)))).ok()
        end
      end
    end)

    test("moves every value by its envelope times the one draw and leaves no envelope", function()
      local list = points({ { 0, 2, 1 }, { 0.5, 4, 0 }, { 1, 2, 0.5 } })
      local shifted = aging_common.shift(list, 0, -0.5, blend, distance)

      expect(near(shifted[1].value, 1.5)).ok()
      expect(near(shifted[2].value, 4)).ok()
      expect(near(shifted[3].value, 1.75)).ok()

      for _, point in shifted do
        expect(point.envelope).toBe(0)
      end
    end)

    test("past the end holds the last value", function()
      local shifted = aging_common.shift(points({ { 0, 1 }, { 1, 3 } }), 1, 0, blend, distance)

      expect(#shifted).toBe(2)
      expect(shifted[1].value).toBe(3)
      expect(shifted[2].value).toBe(3)
    end)

    test("keeps within the engine's twenty keypoints", function()
      local list = {}

      for i = 0, 19 do
        table.insert(list, { i / 19, (i % 3) * 2 })
      end

      local shifted = aging_common.shift(points(list), 0.5 / 19, 0, blend, distance)

      expect(#shifted <= aging_common.MAX_POINTS).ok()
      expect(shifted[1].time).toBe(0)
      expect(shifted[#shifted].time).toBe(1)
    end)

    test("blends colors", function()
      local list = {
        { time = 0, value = Color3.new(1, 0, 0), envelope = 0 },
        { time = 1, value = Color3.new(0, 0, 1), envelope = 0 },
      }

      local shifted = aging_common.shift(list, 0.5, 0, function(a, b, t)
        return a:Lerp(b, t)
      end, function(a, b)
        return math.abs(a.R - b.R)
      end)

      expect(near(shifted[1].value.R, 0.5)).ok()
      expect(near(shifted[1].value.B, 0.5)).ok()
    end)
  end)

  harness.describe("aging_common.ticks", function()
    test("a steady rate makes its count over any split of frames", function()
      local ages = {}

      for _, dt in { 1 / 60, 1 / 30, 0.07 } do
        local carry, count, elapsed = 0, 0, 0

        while elapsed < 3 - 1e-9 do
          local step = math.min(dt, 3 - elapsed)

          carry = aging_common.ticks(carry, 25, step, ages)
          count += #ages
          elapsed += step
        end

        expect(count).toBe(75)
      end
    end)

    test("ages each birth by the time left in its frame, oldest first", function()
      local ages = {}
      local carry = aging_common.ticks(0.5, 10, 0.25, ages)

      -- crossings at counts 1, 2 and 3 of 0.5 to 3
      expect(#ages).toBe(3)
      expect(near(ages[1], 0.25 - 0.05)).ok()
      expect(near(ages[2], 0.25 - 0.15)).ok()
      expect(near(ages[3], 0.25 - 0.25)).ok()
      expect(near(carry, 0)).ok()
    end)
  end)

  harness.describe("rebirth births", function()
    test("one seed draws the same particles every time", function()
      local first = rebirth.new(emitter(30), Random.new(7))
      local second = rebirth.new(emitter(30), Random.new(7))

      first.burst(5)
      second.burst(5)
      runFrames(first, 40, 1 / 60)
      runFrames(second, 40, 1 / 60)

      expect(#first.births).toBe(#second.births)

      for i, birth in first.births do
        local other = second.births[i]

        expect(birth.born).toBe(other.born)
        expect(birth.life).toBe(other.life)
        expect(close(birth.position, other.position)).ok()
        expect(close(birth.velocity, other.velocity)).ok()
        expect(birth.rotation).toBe(other.rotation)
        expect(birth.size).toBe(other.size)
      end

      local third = rebirth.new(emitter(30), Random.new(8))

      third.burst(5)
      expect(third.births[1].life ~= first.births[1].life).ok()
    end)

    test("draws within the emitter's ranges, from its part", function()
      local obj = emitter()
      local ages = rebirth.new(obj, Random.new(3))
      local part = obj.Parent

      ages.burst(200)

      for _, birth in ages.births do
        local speed = vector.magnitude(birth.velocity)
        local offset = part.CFrame:PointToObjectSpace(Vector3.new(birth.position.x, birth.position.y, birth.position.z))

        expect(birth.life >= 1 and birth.life <= 3).ok()
        expect(speed >= 5 - EPSILON and speed <= 10 + EPSILON).ok()
        expect(birth.rotation >= -90 and birth.rotation <= 90).ok()
        expect(math.abs(offset.X) <= 2 + EPSILON and math.abs(offset.Z) <= 1 + EPSILON).ok()
      end
    end)

    test("a rate keeps only the particles still alive", function()
      local obj = emitter(20)

      obj.Lifetime = NumberRange.new(0.48)

      local ages = rebirth.new(obj, Random.new(11))

      runFrames(ages, 120, 1 / 60)

      -- 20 a second living just under half a second
      expect(#ages.births).toBe(10)

      for _, birth in ages.births do
        expect(ages.elapsed - birth.born < 0.48).ok()
      end
    end)

    test("a burst is born at the time it is emitted", function()
      local ages = rebirth.new(emitter(), Random.new(5))

      runFrames(ages, 30, 1 / 60)
      ages.burst(3)

      for _, birth in ages.births do
        expect(near(birth.born, 0.5)).ok()
      end
    end)
  end)
end)
