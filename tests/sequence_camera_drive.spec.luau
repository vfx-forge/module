const keys = require("@mod/sequence/keys")
const player = require("@mod/sequence/player")
const harness = require("@tests/harness")
const scheduler = require("@mod/scheduler")
const camera_drive = require("@mod/sequence/camera_drive")
const camera_track = require("@mod/sequence/camera_track")
const test, expect = harness.test, harness.expect

const HOME = CFrame.new(5, 6, 7) * CFrame.Angles(0, 1, 0)
const POSE = CFrame.new(3, 4, 12) * CFrame.Angles(-0.2, 0.4, 0)
const ORIGIN = CFrame.new(40, 2, -7) * CFrame.Angles(0, 1.2, 0)
const REST = CFrame.new(0, 0, 3)

const HOST = {
  setup = true,
  emit = function() end,
  enable = function() end,
  disable = function() end,
}

-- x = 0 at frame 0 and x = 6 at frame 60, Linear
const DASH = {
  { frame = 0, value = CFrame.identity, style = "Linear", direction = "In" },
  { frame = 60, value = CFrame.new(6, 0, 0), style = "Linear", direction = "In" },
}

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

const function held(cam: any): () -> any
  return function()
    return cam
  end
end

const function near(a: CFrame, b: CFrame): boolean
  const delta = a:Inverse() * b
  const x, y, z = delta:ToEulerAnglesXYZ()

  return delta.Position.Magnitude < 1e-4 and math.max(math.abs(x), math.abs(y), math.abs(z)) < 1e-4
end

const function untouched(cam: any): boolean
  return cam.CameraType == Enum.CameraType.Custom and cam.CFrame == HOME and cam.FieldOfView == 70
end

const function row(parent: Instance?, class: string, name: string, attrs: { [string]: any }): Instance
  const inst = harness.make(class, parent)

  inst.Name = name

  for field, value in attrs do
    inst:SetAttribute(field, value)
  end

  return inst
end

-- notk dashes along x from the origin; the camera holds POSE off the rig's
-- root from frame 20 to past the sequence's end, so only the play's end lets go
-- lune refuses an attribute string that is not UTF-8, so the folder holds a
-- stand-in and the read is handed the track itself; the codec has its own spec
const function withTrack(track: camera_track.Track, read: () -> player.Sequence): player.Sequence
  const decode = camera_track.decode

  camera_track.decode = function()
    return track
  end

  const ok, result = pcall(read)

  camera_track.decode = decode

  if not ok then
    error(result, 0)
  end

  return result
end

const function filmed(): player.Sequence
  const root = row(nil, "Folder", "Root", {})
  const sequence = row(root, "Folder", "Dash", { version = 1, fps = 60, length = 90, runtime = "3.3.0" })
  const notk = row(sequence, "Folder", "notk", { kind = "rig", order = 1, rest = REST })
  const samples = {}

  for _, entry in DASH do
    const value = row(notk, "CFrameValue", tostring(entry.frame), { style = "Linear" }) :: CFrameValue

    value.Value = entry.value
  end

  for _ = 1, 100 do
    table.insert(samples, { cframe = POSE, fov = 50, cut = false })
  end

  sequence:SetAttribute("camera_track", "baked")

  return withTrack({ fps = 60, first = 20, samples = samples }, function()
    return player.new(root, HOST)
  end)
end

const function playCamera(): any
  const cam = workspace.CurrentCamera :: any

  cam.CameraType = Enum.CameraType.Custom
  cam.CFrame = HOME
  cam.FieldOfView = 70

  return cam
end

const function forget(cam: any)
  cam.CameraType = nil
  cam.FieldOfView = nil
  cam.CFrame = CFrame.identity
end

const function frames(count: number)
  scheduler.start()

  for _ = 1, count do
    harness.render(1 / 60)
  end

  scheduler.stop()
end

harness.suite(function()
  harness.describe("sequence camera drive", function()
    test("inside the span the camera is scriptable and placed from the anchor", function()
      const track = build()
      const cam = camera()
      const anchor = CFrame.new(0, 0, 100)
      const drive = camera_drive.new(track, held(cam), function()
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
      const drive = camera_drive.new(track, held(cam), function()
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
      const drive = camera_drive.new(track, held(cam), function()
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
      const drive = camera_drive.new(build(), held(cam), function()
        return CFrame.new(0, 0, 100)
      end)

      drive.step(99)
      expect(untouched(cam)).toBe(true)

      drive.step(130)
      expect(untouched(cam)).toBe(false)

      drive.step(160.5)
      expect(untouched(cam)).toBe(true)
    end)

    test("a camera handed back is carried as far as its subject moved, and keeps its look", function()
      const cam = camera()
      const subject = harness.make("Part") :: Part
      const drive = camera_drive.new(build(), held(cam), function()
        return CFrame.new(0, 0, 100)
      end)

      subject.CFrame = CFrame.new(2, 3, 4)
      cam.CameraSubject = subject
      drive.step(130)

      subject.CFrame = CFrame.new(2, 3, -36)
      drive.step(160.5)

      expect(near(cam.CFrame, HOME + Vector3.new(0, 0, -40))).toBe(true)
      expect(cam.CameraType).toBe(Enum.CameraType.Custom)
    end)

    test("a fixed camera gets its own view back, wherever its subject went", function()
      const cam = camera()
      const subject = harness.make("Part") :: Part
      const drive = camera_drive.new(build(), held(cam), function()
        return CFrame.new(0, 0, 100)
      end)

      cam.CameraType = Enum.CameraType.Fixed
      cam.CameraSubject = subject
      drive.step(130)

      subject.CFrame = CFrame.new(0, 0, -40)
      drive.stop()

      expect(cam.CFrame).toBe(HOME)
      expect(cam.CameraType).toBe(Enum.CameraType.Fixed)
    end)

    test("an older drive left on top restates its own frame, not one from before it was overtaken", function()
      const track = build()
      const cam = camera()
      const first = camera_drive.new(track, held(cam), function()
        return CFrame.new(0, 0, 100)
      end)
      const second = camera_drive.new(track, held(cam), function()
        return CFrame.new(50, 0, 0)
      end)

      first.step(110)
      second.step(120)
      first.step(130)
      second.stop()
      first.restate()

      expect(near(cam.CFrame, CFrame.new(0, 0, 100) * (camera_track.at(track, 130)))).toBe(true)

      first.stop()
    end)

    test("a camera the game held scriptable gets its own view back, wherever its subject went", function()
      const cam = camera()
      const subject = harness.make("Part") :: Part
      const drive = camera_drive.new(build(), held(cam), function()
        return CFrame.new(0, 0, 100)
      end)

      cam.CameraType = Enum.CameraType.Scriptable
      cam.CameraSubject = subject
      drive.step(130)

      subject.CFrame = CFrame.new(0, 0, -40)
      drive.stop()

      expect(cam.CFrame).toBe(HOME)
      expect(cam.CameraType).toBe(Enum.CameraType.Scriptable)
    end)

    test("a lap back into the span takes the camera and the anchor again", function()
      const track = build()
      const cam = camera()
      local anchor = CFrame.new(0, 0, 100)
      const drive = camera_drive.new(track, held(cam), function()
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
      const drive = camera_drive.new(build(), held(cam), function()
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

    test("overlapping drives keep the camera until the last lets go", function()
      const track = build()
      const cam = camera()
      const first = camera_drive.new(track, held(cam), function()
        return CFrame.new(0, 0, 100)
      end)
      const second = camera_drive.new(track, held(cam), function()
        return CFrame.new(50, 0, 0)
      end)

      first.step(110)
      second.step(120)
      first.step(130)
      expect(near(cam.CFrame, CFrame.new(50, 0, 0) * (camera_track.at(track, 120)))).toBe(true)

      first.stop()
      second.step(140)
      expect(cam.CameraType).toBe(Enum.CameraType.Scriptable)
      expect(near(cam.CFrame, CFrame.new(50, 0, 0) * (camera_track.at(track, 140)))).toBe(true)

      second.stop()
      expect(untouched(cam)).toBe(true)
    end)

    test("a missing camera leaves the drive waiting", function()
      const track = build()
      const cam = camera()
      local current: any = nil
      const drive = camera_drive.new(track, function()
        return current
      end, function()
        return CFrame.new(0, 0, 100)
      end)

      drive.step(110)
      drive.stop()
      current = cam
      drive.step(111)

      expect(cam.CameraType).toBe(Enum.CameraType.Scriptable)
      expect(near(cam.CFrame, CFrame.new(0, 0, 100) * (camera_track.at(track, 111)))).toBe(true)

      drive.stop()
      expect(untouched(cam)).toBe(true)
    end)

    test("stop outside the span changes nothing", function()
      const cam = camera()
      const drive = camera_drive.new(build(), held(cam), function()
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
      const drive = camera_drive.new(track, held(cam), function()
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

  harness.describe("a play's camera", function()
    -- the bake measures from the main root where its keys have it at the
    -- path's first frame, so the play must place from the same point
    test("is placed from the main rig's root at the path's first frame, and stays put as the rig moves on", function()
      const cam = playCamera()
      const handle = filmed():Play({ origin = ORIGIN, rigs = { notk = { model = harness.make("Model") } } })
      const want = ORIGIN * REST * keys.at(DASH, 20) * POSE

      frames(30)
      expect(cam.CameraType).toBe(Enum.CameraType.Scriptable)
      expect(near(cam.CFrame, want)).toBe(true)
      expect(cam.FieldOfView).toBe(50)

      frames(30)
      expect(near(cam.CFrame, want)).toBe(true)

      handle:Stop()
      expect(untouched(cam)).toBe(true)
      forget(cam)
    end)

    test("goes back as the play ends", function()
      const cam = playCamera()
      const handle = filmed():Play({ origin = ORIGIN, rigs = { notk = { model = harness.make("Model") } } })

      frames(80)
      expect(cam.CameraType).toBe(Enum.CameraType.Scriptable)

      frames(30)
      expect(handle:IsPlaying()).toBe(false)
      expect(untouched(cam)).toBe(true)
      forget(cam)
    end)

    -- with deferred signals the game's camera scripts, at Camera priority,
    -- place the camera once more on the frame it turns Scriptable, as their
    -- CameraType handler has not run yet
    test("is written again after the game's camera scripts on the frame it is taken", function()
      const cam = playCamera()
      const FOLLOW = CFrame.new(0, 30, 30)
      const binds = {}
      const running = {
        IsRunning = function()
          return true
        end,
        BindToRenderStep = function(_, _name: string, priority: number, fn: (deltaTime: number) -> ())
          table.insert(binds, { priority = priority, fn = fn })
        end,
        UnbindFromRenderStep = function() end,
      }

      scheduler.stop()
      scheduler.start(running)

      const handle = filmed():Play({ origin = ORIGIN, rigs = { notk = { model = harness.make("Model") } } })
      const want = ORIGIN * REST * keys.at(DASH, 20) * POSE
      local seen = cam.CameraType
      local taken: CFrame? = nil

      table.insert(binds, {
        priority = Enum.RenderPriority.Camera.Value,
        fn = function()
          if seen ~= Enum.CameraType.Scriptable then
            cam.CFrame = FOLLOW
          end
        end,
      })

      table.sort(binds, function(a, b)
        return a.priority < b.priority
      end)

      for _ = 1, 40 do
        for _, bind in binds do
          bind.fn(1 / 60)
        end

        if taken == nil and cam.CameraType == Enum.CameraType.Scriptable then
          taken = cam.CFrame
        end

        -- the scripts' handler runs after the frame
        seen = cam.CameraType
      end

      handle:Stop()
      scheduler.stop()
      scheduler.start()

      -- the view it had when taken is the one the scripts last placed
      expect(taken ~= nil and near(taken, want)).toBe(true)
      expect(cam.CameraType).toBe(Enum.CameraType.Custom)
      expect(cam.CFrame).toBe(FOLLOW)
      expect(cam.FieldOfView).toBe(70)
      forget(cam)
    end)

    test("never takes the camera with camera off", function()
      const cam = playCamera()
      const handle = filmed():Play({
        origin = ORIGIN,
        camera = false,
        rigs = { notk = { model = harness.make("Model") } },
      })

      frames(40)
      expect(untouched(cam)).toBe(true)

      handle:Stop()
      forget(cam)
    end)

    test("a path baked at another fps is refused", function()
      const root = row(nil, "Folder", "Root", {})
      const sequence = row(root, "Folder", "Dash", { version = 1, fps = 60, length = 90, runtime = "3.3.0" })

      row(sequence, "Folder", "notk", { kind = "rig", order = 1, rest = REST })
      sequence:SetAttribute("camera_track", "baked")

      const ok, err = pcall(
        withTrack,
        { fps = 30, first = 0, samples = { { cframe = POSE, fov = 50, cut = false } } },
        function()
          return player.new(root, HOST)
        end
      )

      expect(ok).toBe(false)
      expect(string.find(tostring(err), "baked at 30 fps but the sequence runs at 60", 1, true) ~= nil).toBe(true)
    end)
  end)
end)
