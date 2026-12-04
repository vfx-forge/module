local RunService = game:GetService("RunService")

local clock = require("@mod/clock")
local reader = require("@mod/reader")
local utility = require("@mod/utility")
local lifetime = require("@mod/lifetime")
local scheduler = require("@mod/scheduler")

local Shake = require("@pkg/Shake")

-- a falloff of zero with the camera on its origin divides zero by zero
local MIN_FALLOFF = 1e-3

-- the camera before the last frame's shakes and the camera as it read back
-- after them, kept on the camera itself so every copy of this module, in any
-- context, finds what the others wrote
local BASE_ATTRIBUTE = "ForgeShakeBase"
local WRITTEN_ATTRIBUTE = "ForgeShakeWritten"

type Active = {
  shake: typeof(Shake.new()),
  ref: RayValue,
  falloff: number?,
  thread: thread,
  timeline: clock.Clock,
  done: boolean,
}

local activeShakes: { Active } = {}

-- whether the clock runs under a reel its host is scrubbing rather than
-- playing
local function stilled(timeline: clock.Clock): boolean
  local reel = timeline.reel

  return reel ~= nil and not reel.live
end
local steps: { scheduler.Handle } = {}

-- the hooks game code reads the shake through, which keep the camera unwritten
local hooks: { lifetime.WriteHook } = {}

-- in the editor, the shake the last frame applied, taken back off before the
-- next one is applied
local totalShakeCF = CFrame.identity

-- the camera with the last write's shake taken off. one that no longer reads
-- back that write was written by somebody else since, inside the render step
-- after the shake (a later binding or a RenderStepped connection), since the
-- shake comes off before Stepped and Heartbeat: a script there that turns or
-- leans the camera from where it is builds on the shake, so what they wrote is
-- kept and the shake under it goes. one that places the camera outright there
-- overrides the shake on screen anyway, and is left off by that one frame's
-- shake, where leaving the shake under a lean would have the game's camera
-- build on it every frame
local function unshaken(camera: Camera, base: CFrame, written: CFrame): CFrame
  local current = camera.CFrame

  if current == written then
    return base
  end

  return base * written:Inverse() * current
end

local function undo()
  local camera = workspace.CurrentCamera
  local written = camera:GetAttribute(WRITTEN_ATTRIBUTE)

  if written == nil then
    return
  end

  local base = camera:GetAttribute(BASE_ATTRIBUTE)

  if base ~= nil then
    camera.CFrame = unshaken(camera, base, written)
  end

  camera:SetAttribute(BASE_ATTRIBUTE, nil)
  camera:SetAttribute(WRITTEN_ATTRIBUTE, nil)
end

-- every running shake one frame on: the shakes summed as one CFrame, and the
-- threads of those that ended, taken out of the list
local function advance(camera: any): (CFrame, { thread }?)
  local totalPos = Vector3.zero
  local totalRot = CFrame.identity

  local stillActive = {}
  local finished: { thread }? = nil

  for _, active in activeShakes do
    local pos, rot, isDone = active.shake:Update()

    -- a Speed resting at 0 for good ends the shake outright, with no fade
    if active.timeline.halted then
      isDone = true
    end

    local falloff = active.falloff
    local origin = if falloff
      then active.ref:FindFirstAncestorOfClass("Attachment") or active.ref:FindFirstAncestorWhichIsA("BasePart")
      else nil

    if falloff and origin then
      local originCFrame = utility.getTransformedOriginExtents(origin)
      local originPosition = originCFrame and originCFrame.Position or origin.Position

      local alpha = 1 - math.clamp((camera.CFrame.Position - originPosition).Magnitude / falloff, 0, 1)

      pos *= alpha
      rot *= alpha
    end

    if isDone then
      active.done = true
      finished = finished or {}
      table.insert(finished :: { thread }, active.thread)

      continue
    end

    table.insert(stillActive, active)

    -- one under a reel its host scrubs holds where it is and moves nothing
    if stilled(active.timeline) then
      continue
    end

    totalPos += pos
    totalRot *= CFrame.Angles(rot.X, rot.Y, rot.Z)
  end

  activeShakes = stillActive

  return CFrame.new(totalPos) * totalRot, finished
end

-- woken once the list is settled, since a body that ends here takes its shake
-- out of it
local function wake(finished: { thread }?)
  if finished == nil then
    return
  end

  for _, thread in finished do
    task.spawn(thread)
  end
end

local function apply()
  if #hooks > 0 then
    return
  end

  local running = RunService:IsRunning()

  if #activeShakes == 0 and (running or totalShakeCF == CFrame.identity) then
    return
  end

  local camera = workspace.CurrentCamera

  if not running then
    camera.CFrame *= totalShakeCF:Inverse()

    -- forgotten as soon as it is off, so a frame that throws past here is
    -- not taken off the camera a second time by the next
    totalShakeCF = CFrame.identity

    -- I <3 THE STUDIO CAMERA SYSTEM !!!! YAYAY AIHU;S H;GDFAH GSDFL
    local cf = camera.CFrame
    local rx, ry = cf:ToOrientation()

    -- NO HAX ALLOWED!!!!!!!
    camera.CFrame = CFrame.new(cf.Position) * CFrame.fromOrientation(rx, ry, 0)
  end

  local total, finished = advance(camera)

  if running then
    local current = camera.CFrame
    local base = camera:GetAttribute(BASE_ATTRIBUTE)
    local written = camera:GetAttribute(WRITTEN_ATTRIBUTE)

    -- a camera still holding another copy's shake this frame goes back to
    -- where that copy found it
    local before = if base ~= nil and written ~= nil then unshaken(camera, base, written) else current

    camera.CFrame = current * total

    camera:SetAttribute(BASE_ATTRIBUTE, before)
    camera:SetAttribute(WRITTEN_ATTRIBUTE, camera.CFrame)
  else
    totalShakeCF = total
    camera.CFrame *= total
  end

  wake(finished)
end

-- with a hook connected the shake goes to game code in the compute phase,
-- after every effect's own step, and the camera is never written. a shake
-- the editor already applied comes back off first
local function offer()
  if #hooks == 0 then
    return
  end

  local camera = workspace.CurrentCamera

  if totalShakeCF ~= CFrame.identity then
    camera.CFrame *= totalShakeCF:Inverse()
    totalShakeCF = CFrame.identity
  end

  local total = CFrame.identity
  local finished: { thread }? = nil

  if #activeShakes > 0 then
    total, finished = advance(camera)
  end

  local active = #activeShakes > 0

  for _, hook in hooks do
    hook.Active = active
    hook.Offset = if active then total else CFrame.identity
  end

  wake(finished)
end

local function disconnectSteps()
  for _, step in steps do
    step:Disconnect()
  end

  table.clear(steps)
end

local play = {}

function play.init()
  if #steps > 0 then
    return
  end

  -- the shake comes off as soon as the frame it was drawn in is drawn, so a
  -- script that writes the camera in Stepped or Heartbeat reads and writes
  -- the camera without it: a camera placed there stays exactly where it was
  -- placed, and one turned from where it stands never builds on a shake. the
  -- undo at the start of the next frame stays for a frame this one missed
  -- an engine without PreAnimation, where reading a missing member throws,
  -- has only the next frame's undo
  const found, afterRender = pcall(function()
    return (RunService :: any).PreAnimation
  end)

  if found and afterRender ~= nil then
    table.insert(steps, afterRender:Connect(undo))
  end
  table.insert(steps, scheduler.add("undo", undo, 0, nil, true))
  table.insert(steps, scheduler.add("compute", offer, math.huge, nil, true))
  table.insert(steps, scheduler.add("shake", apply, 0, nil, true))
end

local function quiet(hook: lifetime.WriteHook)
  hook.Connected = false
  hook.Active = false
  hook.Offset = CFrame.identity
end

-- the steps that would take the last shake off go with it, so it is taken
-- off here
function play.deinit()
  undo()

  if totalShakeCF ~= CFrame.identity then
    local camera = workspace.CurrentCamera

    camera.CFrame *= totalShakeCF:Inverse()
    totalShakeCF = CFrame.identity
  end

  for _, hook in hooks do
    quiet(hook)
  end

  table.clear(hooks)

  -- a shake left here would be applied again, from where its clock stopped,
  -- by the next init
  table.clear(activeShakes)
  disconnectSteps()
end

local function unhook(hook: lifetime.WriteHook)
  if not hook.Connected then
    return
  end

  quiet(hook)

  local index = table.find(hooks, hook)

  if index then
    table.remove(hooks, index)
  end
end

-- the shake as an Offset game code applies itself, while the camera is left
-- alone; it has no Value and no Priority
function play.hook(): lifetime.WriteHook
  local hook: lifetime.WriteHook = {
    Connected = true,
    Active = #activeShakes > 0,
    Value = nil,
    Offset = CFrame.identity,
    Priority = nil,
    Disconnect = unhook,
  }

  table.insert(hooks, hook)

  return hook
end

function play.emit(ctx: reader.Ctx, attrs: any)
  local ref = ctx.ref :: RayValue
  local scope = ctx.scope

  local emitDuration = attrs.EmitDuration
  local sustained = emitDuration > 0

  local shake = Shake.new()
  shake.Sustain = sustained
  shake.Amplitude = attrs.Amplitude
  shake.Frequency = attrs.Frequency
  shake.FadeInTime = attrs.FadeInTime
  shake.FadeOutTime = attrs.FadeOutTime
  shake.SustainTime = attrs.SustainTime
  shake.PositionInfluence = attrs.PositionInfluence
  shake.RotationInfluence = attrs.RotationInfluence

  local elapsed = 0

  shake.TimeFunction = function()
    return elapsed
  end

  lifetime.wait(scope, attrs.EmitDelay)

  -- only play shakes the view: a shake a scrub reaches does nothing
  if stilled(scope.clock) then
    return
  end

  lifetime.speed(scope, attrs.Speed)

  -- the shake's own time is the effect's clock, so a pause holds the camera
  -- where the shake has it
  lifetime.step(scope, function(deltaTime: number)
    elapsed += deltaTime
  end)

  local active: Active = {
    shake = shake,
    ref = ref,
    falloff = if attrs.FalloffEnabled then math.max(attrs.FalloffDistance, MIN_FALLOFF) else nil,
    thread = coroutine.running(),
    timeline = scope.clock,
    done = false,
  }

  table.insert(activeShakes, active)

  -- a shake cleared before it is done stops with its effect
  lifetime.hold(scope, function()
    local index = table.find(activeShakes, active)

    if index then
      table.remove(activeShakes, index)
    end
  end)

  shake:Start()

  if sustained then
    lifetime.wait(scope, emitDuration)
    shake:StopSustain()
  end

  if not active.done then
    coroutine.yield()
  end
end

return play
