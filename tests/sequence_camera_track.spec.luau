const harness = require("@tests/harness")
const camera_track = require("@mod/sequence/camera_track")
const test, expect = harness.test, harness.expect

const function sample(cframe: CFrame, fov: number, cut: boolean)
  return { cframe = cframe, fov = fov, cut = cut }
end

const function build(fps: number, first: number)
  return {
    fps = fps,
    first = first,
    samples = {
      sample(CFrame.new(1000, -20, 3.5) * CFrame.Angles(0.3, -0.2, 0.1), 24, false),
      sample(CFrame.new(0, 0, 0) * CFrame.fromAxisAngle(Vector3.new(0, 1, 0), math.rad(179)), 69.87, true),
      sample(CFrame.new(-4, 8, 12) * CFrame.Angles(-1, 2, 0.5), 120, false),
    },
  }
end

const function axisGap(a: CFrame, b: CFrame): number
  const delta = a:Inverse() * b
  const x, y, z = delta:ToEulerAnglesXYZ()

  return math.max(math.abs(x), math.abs(y), math.abs(z))
end

harness.suite(function()
  harness.describe("sequence camera track", function()
    test("a track reads back frame for frame", function()
      for _, pair in { { 60, 0 }, { 30, 133 } } do
        const track = build(pair[1], pair[2])
        const back, why = camera_track.decode(camera_track.encode(track))

        expect(why).toBe(nil)
        expect(back.fps).toBe(pair[1])
        expect(back.first).toBe(pair[2])
        expect(#back.samples).toBe(3)

        for i, want in track.samples do
          const got = back.samples[i]

          expect((got.cframe.Position - want.cframe.Position).Magnitude < 1e-3).toBe(true)
          expect(axisGap(got.cframe, want.cframe) < 1e-3).toBe(true)
          expect(math.abs(got.fov - want.fov) < 0.01).toBe(true)
          expect(got.cut).toBe(want.cut)
        end
      end
    end)

    test("a frame between two samples is blended", function()
      const track = build(60, 10)
      const cframe, fov = camera_track.at(track, 10.5)
      const mid = (track.samples[1].cframe.Position + track.samples[2].cframe.Position) / 2

      expect((cframe.Position - mid).Magnitude < 1e-3).toBe(true)
      expect(math.abs(fov - (24 + 69.87) / 2) < 1e-6).toBe(true)
    end)

    test("a cut holds its sample until the next frame", function()
      const track = build(60, 10)
      const cframe, fov = camera_track.at(track, 10 + 1.9)

      expect(cframe).toBe(track.samples[2].cframe)
      expect(fov).toBe(69.87)
    end)

    test("the last sample holds to the end of the span", function()
      const track = build(60, 10)
      const cframe, fov = camera_track.at(track, 12)

      expect(cframe).toBe(track.samples[3].cframe)
      expect(fov).toBe(120)
    end)

    test("a frame outside the span is nil", function()
      const track = build(60, 10)

      expect(camera_track.at(track, 9.99)).toBe(nil)
      expect(camera_track.at(track, 12.01)).toBe(nil)
    end)

    test("a newer format is refused", function()
      const text = camera_track.encode(build(60, 0))
      const newer = `{string.sub(text, 1, 4)}{string.char(2)}{string.sub(text, 6)}`
      const back, why = camera_track.decode(newer)

      expect(back).toBe(nil)
      expect(why).toBe("camera track format 2 is newer than this forge-vfx reads (1)")
    end)

    test("a cut short text is refused", function()
      const text = camera_track.encode(build(60, 0))
      const back, why = camera_track.decode(string.sub(text, 1, -2))

      expect(back).toBe(nil)
      expect(string.find(why, "length", 1, true) ~= nil).toBe(true)
    end)
  end)
end)
