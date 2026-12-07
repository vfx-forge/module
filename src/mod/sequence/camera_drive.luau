const camera_track = require("@mod/sequence/camera_track")

export type Drive = { step: (frame: number) -> (), stop: () -> () }

type Hold = { cameraType: Enum.CameraType, cframe: CFrame, fov: number, holders: { {} } }

const camera_drive = {}

-- overlapping plays share one camera: the first to take it keeps what it was,
-- the newest holder places it, and it goes back once the last lets go
const Held: { [any]: Hold } = {}

function camera_drive.new(track: camera_track.Track, cameraOf: () -> any, anchor: () -> CFrame?): Drive
  const token = {}

  local camera: any = nil
  local from = CFrame.identity

  const function stop()
    if camera == nil then
      return
    end

    const held = camera
    const hold = Held[held]

    camera = nil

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
    held.FieldOfView = hold.fov
    held.CameraType = hold.cameraType

    -- a camera the game's scripts place takes their view from the next frame
    -- on; the view from before the shot is stale by then, a character that
    -- moved meanwhile left behind
    if hold.cameraType == Enum.CameraType.Scriptable then
      held.CFrame = hold.cframe
    end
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
        hold = { cameraType = found.CameraType, cframe = found.CFrame, fov = found.FieldOfView, holders = {} }
        Held[found] = hold
        found.CameraType = Enum.CameraType.Scriptable
      end

      table.insert(hold.holders, token)
      camera = found
      from = taken
    end

    const holders = Held[camera].holders

    if holders[#holders] ~= token then
      return
    end

    camera.CFrame = from * cframe
    camera.FieldOfView = fov
  end

  return { step = step, stop = stop }
end

return camera_drive
