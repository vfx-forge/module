const harness = require("@tests/harness")
const camera_drive = require("@mod/sequence/camera_drive")
const camera_track = require("@mod/sequence/camera_track")
const test, expect = harness.test, harness.expect

const HOME = CFrame.new(5, 6, 7) * CFrame.Angles(0, 1, 0)

const function build()
  const samples = {}

  for i = 1, 61 do
    table.insert(samples, {
      cframe = CFrame.new(i, 2, -i) * CFrame.Angles(0, i / 20, 0),
      fov = 40 + i / 2,
      cut = false,
    })
  end

  return { fps = 60, first = 100, samples = samples }
end

const function camera()
  return { CameraType = Enum.CameraType.Custom, CFrame = HOME, FieldOfView = 70 }
end

const function near(a: CFrame, b: CFrame): boolean
  const delta = a:Inverse() * b
  const x, y, z = delta:ToEulerAnglesXYZ()

  return delta.Position.Magnitude < 1e-4 and math.max(math.abs(x), math.abs(y), math.abs(z)) < 1e-4
end

const function untouched(cam: any): boolean
  return cam.CameraType == Enum.CameraType.Custom and cam.CFrame == HOME and cam.FieldOfView == 70
end

harness.suite(function()
  harness.describe("sequence camera drive", function()
    test("inside the span the camera is scriptable and placed from the anchor", function()
      const track = build()
      const cam = camera()
      const anchor = CFrame.new(0, 0, 100)
      const drive = camera_drive.new(track, cam, function()
        return anchor
      end)

      drive.step(110.5)

      const cframe, fov = camera_track.at(track, 110.5)

      expect(cam.CameraType).toBe(Enum.CameraType.Scriptable)
      expect(near(cam.CFrame, anchor * cframe)).toBe(true)
      expect(math.abs(cam.FieldOfView - fov) < 1e-6).toBe(true)
    end)

    test("the anchor is taken once", function()
      const track = build()
      const cam = camera()
      local anchor = CFrame.new(0, 0, 100)
      local calls = 0
      const drive = camera_drive.new(track, cam, function()
        calls += 1

        return anchor
      end)

      drive.step(100)
      anchor = CFrame.new(50, 0, 0)
      drive.step(120)

      expect(calls).toBe(1)
      expect(near(cam.CFrame, CFrame.new(0, 0, 100) * (camera_track.at(track, 120)))).toBe(true)
    end)

    test("a late start takes the anchor where it first steps in", function()
      const track = build()
      const cam = camera()
      local calls = 0
      local takenAt: number? = nil
      local frame = 0
      const drive = camera_drive.new(track, cam, function()
        calls += 1
        takenAt = frame

        return CFrame.new(0, 0, 100)
      end)

      for _, at in { 140, 141.25, 150 } do
        frame = at
        drive.step(at)
      end

      expect(calls).toBe(1)
      expect(takenAt).toBe(140)
      expect(near(cam.CFrame, CFrame.new(0, 0, 100) * (camera_track.at(track, 150)))).toBe(true)
    end)

    test("leaving the span puts the camera back", function()
      const cam = camera()
      const drive = camera_drive.new(build(), cam, function()
        return CFrame.new(0, 0, 100)
      end)

      drive.step(99)
      expect(untouched(cam)).toBe(true)

      drive.step(130)
      expect(untouched(cam)).toBe(false)

      drive.step(160.5)
      expect(untouched(cam)).toBe(true)
    end)

    test("a lap back into the span takes the camera and the anchor again", function()
      const track = build()
      const cam = camera()
      local anchor = CFrame.new(0, 0, 100)
      const drive = camera_drive.new(track, cam, function()
        return anchor
      end)

      drive.step(130)
      drive.step(170)
      anchor = CFrame.new(50, 0, 0)
      drive.step(110)

      expect(cam.CameraType).toBe(Enum.CameraType.Scriptable)
      expect(near(cam.CFrame, anchor * (camera_track.at(track, 110)))).toBe(true)

      drive.stop()
      expect(untouched(cam)).toBe(true)
    end)

    test("stop inside the span puts the camera back", function()
      const cam = camera()
      const drive = camera_drive.new(build(), cam, function()
        return CFrame.new(0, 0, 100)
      end)

      drive.step(130)
      drive.stop()
      expect(untouched(cam)).toBe(true)

      -- a second stop finds the camera the game moved since and leaves it
      cam.CFrame = CFrame.new(1, 1, 1)
      drive.stop()
      expect(cam.CFrame).toBe(CFrame.new(1, 1, 1))
    end)

    test("stop outside the span changes nothing", function()
      const cam = camera()
      const drive = camera_drive.new(build(), cam, function()
        return CFrame.new(0, 0, 100)
      end)

      drive.step(50)
      cam.FieldOfView = 55
      drive.stop()

      expect(cam.FieldOfView).toBe(55)
      expect(cam.CameraType).toBe(Enum.CameraType.Custom)
      expect(cam.CFrame).toBe(HOME)
    end)

    test("a missing anchor leaves the camera alone", function()
      const track = build()
      const cam = camera()
      local anchor: CFrame? = nil
      const drive = camera_drive.new(track, cam, function()
        return anchor
      end)

      drive.step(100)
      drive.step(101)
      expect(untouched(cam)).toBe(true)

      anchor = CFrame.new(0, 0, 100)
      drive.step(102)
      expect(cam.CameraType).toBe(Enum.CameraType.Scriptable)
      expect(near(cam.CFrame, CFrame.new(0, 0, 100) * (camera_track.at(track, 102)))).toBe(true)

      drive.stop()
      expect(untouched(cam)).toBe(true)
    end)
  end)
end)
