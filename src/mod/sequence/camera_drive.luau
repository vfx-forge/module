const camera_track = require("@mod/sequence/camera_track")

export type Drive = { step: (frame: number) -> (), stop: () -> () }

type Saved = { cameraType: Enum.CameraType, cframe: CFrame, fov: number }

const camera_drive = {}

function camera_drive.new(track: camera_track.Track, camera: any, anchor: () -> CFrame?): Drive
  local saved: Saved? = nil
  local from = CFrame.identity

  const function stop()
    if saved == nil then
      return
    end

    camera.CFrame = saved.cframe
    camera.FieldOfView = saved.fov
    camera.CameraType = saved.cameraType
    saved = nil
  end

  const function step(frame: number)
    const cframe, fov = camera_track.at(track, frame)

    if cframe == nil then
      stop()

      return
    end

    if saved == nil then
      const taken = anchor()

      if taken == nil then
        return
      end

      from = taken
      saved = { cameraType = camera.CameraType, cframe = camera.CFrame, fov = camera.FieldOfView }
      camera.CameraType = Enum.CameraType.Scriptable
    end

    camera.CFrame = from * cframe
    camera.FieldOfView = fov
  end

  return { step = step, stop = stop }
end

return camera_drive
