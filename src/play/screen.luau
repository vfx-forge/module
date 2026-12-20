local clock = require("@mod/clock")
local reader = require("@mod/reader")
local utility = require("@mod/utility")
local lifetime = require("@mod/lifetime")
local registry = require("@mod/registry")
local scheduler = require("@mod/scheduler")

local pool = require("@srv/pool")
local mover = require("@srv/mover")

local Spin = require("@vfx/spin")

local play = {}

play.engine = {
  -- a part outside the workspace is never drawn, wherever it is placed
  drawn = function(part: BasePart)
    return part:IsDescendantOf(workspace)
  end,
}

function play.emit(ctx: reader.Ctx, attrs: any)
  local ref = ctx.ref :: BasePart
  local scope = ctx.scope

  if not attrs.Enabled or lifetime.lock(scope, ref) then
    return
  end

  -- a part under a model that moves would fight it for the camera
  local anc = ref:FindFirstAncestorOfClass("Model")
  local ancModule = if anc then registry.of(anc) else nil

  if anc and ancModule == Spin and not Spin.static((registry.read(anc, ancModule)), anc) then
    return
  end

  local scale = attrs.PartScale
  local distance = attrs.PartDistance

  local pos = attrs.OffsetPosition
  local rot = attrs.OffsetRotation * utility.DEG_TO_RAD

  -- the size and frame the part is held at in front of the camera
  local function placement(part: BasePart): (Vector3, CFrame)
    local camera = workspace.CurrentCamera

    local halfFovRad = math.rad(camera.FieldOfView / 2)
    local height = math.tan(halfFovRad) * distance * 2
    local width = (camera.ViewportSize.X / camera.ViewportSize.Y) * height

    local cf = camera.CFrame * CFrame.new(0, 0, -distance)

    return Vector3.new(width, height, part.Size.Z) * scale,
      cf * CFrame.new(pos) * CFrame.fromOrientation(rot.x, rot.y, rot.z)
  end

  local frame: () -> ()
  local part = ref

  if play.engine.drawn(ref) then
    local originalCF = ref.CFrame
    local originalSize = ref.Size
    local originalColGroup = ref.CollisionGroup

    ref.CollisionGroup = "ForgeMouseIgnore"

    lifetime.hold(scope, function()
      ref.Size = originalSize
      ref.CFrame = originalCF
      ref.CollisionGroup = originalColGroup ~= "" and originalColGroup or "Default"
    end)

    function frame()
      ref.Size, ref.CFrame = placement(ref)
    end
  else
    -- a template kept outside the workspace plays on a copy of itself and
    -- everything under it, placed in the workspace. its first pose is written
    -- at once, before anything under it starts, so nothing plays where the
    -- template sits
    const copy = pool.take(scope, ref, false, true) :: BasePart
    part = copy

    -- a look held just ahead of the camera, never a body a touch or a ray
    -- of the game's can meet, nor a shade cast on the ground below it
    copy.CastShadow = false
    copy.CanCollide = false
    copy.CanTouch = false
    copy.CanQuery = false
    copy.Massless = true
    copy.CollisionGroup = "ForgeMouseIgnore"
    copy.Size, copy.CFrame = placement(copy)

    function frame()
      const size, cframe = placement(copy)

      copy.Size = size
      mover.move(scope, copy, cframe)
    end
  end

  -- placed once the camera has settled, and before anything that follows it
  lifetime.step(scope, frame, "screen")

  -- a reel's frames run only when its host steps them: the sequencer plays
  -- them from Heartbeat, before the editor moves its camera for the frame
  -- drawn (measured 2026-12-07, a frame behind, half the screen at a short
  -- distance), and not at all while paused. so the part is placed again in
  -- every global frame, on real time and outside the reel
  if scope.clock.reel ~= nil then
    const placing = scheduler.add("screen", frame, scope.depth, nil, false, clock.REAL)

    lifetime.hold(scope, function()
      placing:Disconnect()
    end)
  end

  -- the part stays placed until the last effect under it finishes
  local children = lifetime.join(scope)

  scope.effects.emitNested(part, scope.depth + 1, scope, children, ref)
  lifetime.awaitJoin(children)
end

return play
