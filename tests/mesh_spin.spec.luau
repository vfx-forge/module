const harness = require("@tests/harness")

const spin_common = require("@mod/common/spin")

const test, expect = harness.test, harness.expect
const CFrame = harness.datatypes.CFrame
const Vector3 = harness.datatypes.Vector3

const EPSILON = 1e-4

const function same(a: CFrame, b: CFrame): boolean
  for _, axis in { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis } do
    if (a:VectorToWorldSpace(axis) - b:VectorToWorldSpace(axis)).Magnitude > EPSILON then
      return false
    end
  end

  return true
end

-- a Rotation in degrees as the mesh effect turns a piece by it
const function turn(x: number, y: number, z: number): CFrame
  return CFrame.fromOrientation(math.rad(x), math.rad(y), math.rad(z))
end

-- a RotSpeed in degrees a second as the effect reads it
const function rate(x: number, y: number, z: number): vector
  return vector.create(math.rad(x), math.rad(y), math.rad(z))
end

-- the pose after `seconds` stepped at `fps`
const function played(start: CFrame, spin: vector, seconds: number, fps: number): CFrame
  local rotation = start

  for _ = 1, math.round(seconds * fps) do
    rotation = spin_common.step(rotation, spin, 1 / fps)
  end

  return rotation
end

harness.suite(function()
  test("a spin turns about the world axis, whatever the Rotation", function()
    const start = turn(40, 30, 0)
    const pose = played(start, rate(90, 0, 0), 1, 60)

    -- a quarter turn about world X put before the Rotation, not after it
    expect(same(pose, CFrame.Angles(math.rad(90), 0, 0) * start)).toBe(true)
    expect(same(pose, start * CFrame.Angles(math.rad(90), 0, 0))).toBe(false)
  end)

  test("two axes at once turn about the one axis between them", function()
    const start = turn(0, 0, 25)
    const pose = played(start, rate(90, 90, 0), 2, 60)
    const axis = Vector3.new(1, 1, 0).Unit
    const angle = math.rad(90) * math.sqrt(2) * 2

    expect(same(pose, CFrame.fromAxisAngle(axis, angle) * start)).toBe(true)
  end)

  test("the pose at a time does not depend on the frame rate", function()
    const start = turn(10, -60, 35)
    const spin = rate(-45, 120, 30)

    expect(same(played(start, spin, 1.5, 30), played(start, spin, 1.5, 240))).toBe(true)
    expect(same(played(start, spin, 1.5, 60), spin_common.step(start, spin, 1.5))).toBe(true)
  end)

  test("no spin and no time leave the turn as it was", function()
    const start = turn(15, 75, -20)

    expect(spin_common.step(start, vector.zero, 1 / 60)).toBe(start)
    expect(spin_common.step(start, rate(0, 90, 0), 0)).toBe(start)
  end)
end)
