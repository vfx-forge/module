const camera_track = require("@mod/sequence/camera_track")

export type Drive = { step: (frame: number) -> (), restate: () -> (), stop: () -> () }

type Hold = { cameraType: Enum.CameraType, cframe: CFrame, fov: number, focus: Vector3?, holders: { {} } }

const camera_drive = {}

-- overlapping plays share one camera: the first to take it keeps what it was,
-- the newest holder places it, and it goes back once the last lets go
const Held: { [any]: Hold } = {}

-- the point the game's camera scripts turn the camera around: its subject
const function focusOf(cam: any): Vector3?
  const subject = cam.CameraSubject

  if typeof(subject) ~= "Instance" then
    return nil
  end

  if subject:IsA("Humanoid") then
    const root = subject.RootPart

    return if root then root.Position else nil
  end

  if subject:IsA("BasePart") then
    return subject.CFrame.Position
  end

  return if subject:IsA("Model") then subject:GetPivot().Position else nil
end

-- the camera types the camera scripts place around the subject each frame.
-- the rest read where the camera stands (Fixed and Watch take their position
-- from its CFrame), so a view moved for them stays moved for good
const AROUND_SUBJECT = {
  [Enum.CameraType.Custom] = true,
  [Enum.CameraType.Follow] = true,
  [Enum.CameraType.Track] = true,
  [Enum.CameraType.Attach] = true,
  [Enum.CameraType.Orbital] = true,
}

-- the view from before the shot, carried as far as its subject moved since.
-- measured 2026-12-07 in a Play test of a place with deferred signals: the
-- camera scripts place nothing on the frame the camera is handed back, so
-- that frame showed where the character stood before the shot, 40 studs
-- behind it. with immediate signals they place it themselves in that frame,
-- reading only its look, which this keeps
const function handedBack(cam: any, hold: Hold): CFrame
  if not AROUND_SUBJECT[hold.cameraType] or hold.focus == nil then
    return hold.cframe
  end

  const now = focusOf(cam)

  return if now then hold.cframe + (now - hold.focus) else hold.cframe
end

function camera_drive.new(track: camera_track.Track, cameraOf: () -> any, anchor: () -> CFrame?): Drive
  const token = {}

  local camera: any = nil
  local from = CFrame.identity
  local placed: CFrame? = nil
  local placedFov = 0

  const function stop()
    if camera == nil then
      return
    end

    const held = camera
    const hold = Held[held]

    camera = nil
    placed = nil

    if hold == nil then
      return
    end

    const index = table.find(hold.holders, token)

    if index then
      table.remove(hold.holders, index)
    end

    if #hold.holders > 0 then
      return
    end

    Held[held] = nil
    held.CFrame = handedBack(held, hold)
    held.FieldOfView = hold.fov
    held.CameraType = hold.cameraType
  end

  const function step(frame: number)
    const cframe, fov = camera_track.at(track, frame)

    if cframe == nil then
      stop()

      return
    end

    if camera == nil then
      const found = cameraOf()

      if found == nil then
        return
      end

      const taken = anchor()

      if taken == nil then
        return
      end

      local hold = Held[found]

      if hold == nil then
        hold = {
          cameraType = found.CameraType,
          cframe = found.CFrame,
          fov = found.FieldOfView,
          focus = focusOf(found),
          holders = {},
        }

        Held[found] = hold
        found.CameraType = Enum.CameraType.Scriptable
      end

      table.insert(hold.holders, token)
      camera = found
      from = taken
    end

    -- kept under a newer holder too, so the frame its holder lets go of the
    -- camera restates this frame's view rather than an old one
    placed = from * cframe
    placedFov = fov

    const holders = Held[camera].holders

    if holders[#holders] ~= token then
      return
    end

    camera.CFrame = placed
    camera.FieldOfView = fov
  end

  -- the frame's view written again after the game's camera scripts: with
  -- deferred signals their CameraType handler has not run on the frame the
  -- camera is taken, so they still placed it once, over the shot
  const function restate()
    if camera == nil or placed == nil then
      return
    end

    const holders = Held[camera].holders

    if holders[#holders] ~= token then
      return
    end

    camera.CFrame = placed
    camera.FieldOfView = placedFov
  end

  return { step = step, restate = restate, stop = stop }
end

return camera_drive
