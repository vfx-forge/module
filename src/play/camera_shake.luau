local RunService = game:GetService("RunService")

local clock = require("@mod/clock")
local reader = require("@mod/reader")
local utility = require("@mod/utility")
local lifetime = require("@mod/lifetime")
local scheduler = require("@mod/scheduler")
local shake_target = require("@mod/shake_target")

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

  -- what the shake moves in place of the camera, if anything
  target: Instance?,
}

local activeShakes: { Active } = {}

-- the shakes that move a target rather than the camera, which a hook never
-- takes and a scrub still shows, each at its own time
local targetShakes: { Active } = {}

-- whether the clock runs under a reel its host is scrubbing rather than
-- playing
local function stilled(timeline: clock.Clock): boolean
  local reel = timeline.reel

  return reel ~= nil and not reel.live
end
local steps: { scheduler.Handle } = {}

-- the editor's one shot Heartbeat connection that takes the targets' shakes
-- off, while one is waiting
local afterHeartbeat: RBXScriptConnection? = nil

-- the hooks game code reads the shake through, which keep the camera unwritten
local hooks: { lifetime.WriteHook } = {}

-- in the editor, the camera before the last frame's shake and the camera as
-- that shake left it
local editorBase: CFrame? = nil
local editorWritten: CFrame? = nil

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

local function undoCamera()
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

-- the editor camera put back exactly where the shake found it. measured
-- 2026-12-07: taking the shake off by its inverse left a still edit camera
-- 7.6 degrees off where it started, and the roll zeroed every frame to hide
-- such drift was the user's own, lost for good
local function liftEditor()
  local base, written = editorBase, editorWritten

  if base == nil or written == nil then
    return
  end

  editorBase = nil
  editorWritten = nil

  local camera = workspace.CurrentCamera

  camera.CFrame = unshaken(camera, base, written)
end

local function undo()
  undoCamera()
  liftEditor()
  shake_target.liftAll()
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

-- the editor has no PreAnimation, so a shake comes off at the next Heartbeat,
-- ahead of a sequencer preview or a script stepping there: a connection made
-- after theirs runs before them (measured 2026-12-06, Heartbeat runs its
-- newest connection first), and ahead of the edit camera, which moves after
-- Heartbeat and so never sees the shake
local function liftAtHeartbeat()
  if afterHeartbeat ~= nil or RunService:IsRunning() then
    return
  end

  const found, heartbeat = pcall(function()
    return (RunService :: any).Heartbeat
  end)

  if not found or heartbeat == nil then
    return
  end

  afterHeartbeat = heartbeat:Once(function()
    afterHeartbeat = nil
    undo()
  end)
end

-- every target's shakes summed and put on it for the frame to be drawn, from
-- where its own motion has it now: the shake came off once the last frame
-- was drawn, so an animation, a tween, physics or a sequence moves it
-- unshaken in between, and the shake is never in what they read
local function shakeTargets()
  if #targetShakes == 0 then
    return
  end

  local totals: { [Instance]: CFrame } = {}
  local stillActive = {}
  local finished: { thread }? = nil

  for _, active in targetShakes do
    local pos, rot, isDone = active.shake:Update()

    if active.timeline.halted then
      isDone = true
    end

    if isDone then
      active.done = true
      finished = finished or {}
      table.insert(finished :: { thread }, active.thread)

      continue
    end

    table.insert(stillActive, active)

    local target = active.target :: Instance

    totals[target] = (totals[target] or CFrame.identity) * shake_target.offset(pos, rot)
  end

  targetShakes = stillActive

  -- a target taken out of the place is left alone, rather than warned about
  -- every frame until its shake ends
  for target, total in totals do
    if target.Parent ~= nil then
      shake_target.place(target, total)
    end
  end

  if next(totals) ~= nil then
    liftAtHeartbeat()
  end

  wake(finished)
end

local function apply()
  if #hooks > 0 then
    return
  end

  local running = RunService:IsRunning()

  if #activeShakes == 0 and (running or editorWritten == nil) then
    return
  end

  local camera = workspace.CurrentCamera

  -- forgotten as soon as it is off, so a frame that throws past here leaves
  -- the camera on its base
  if not running then
    liftEditor()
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
  elseif #activeShakes > 0 then
    local base = camera.CFrame

    camera.CFrame = base * total
    editorBase = base
    editorWritten = camera.CFrame
    liftAtHeartbeat()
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

  liftEditor()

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

-- whether a shake still running moves `target`
local function shaking(target: Instance): boolean
  for _, active in targetShakes do
    if active.target == target then
      return true
    end
  end

  return false
end

local function disconnectSteps()
  for _, step in steps do
    step:Disconnect()
  end

  table.clear(steps)

  if afterHeartbeat ~= nil then
    afterHeartbeat:Disconnect()
    afterHeartbeat = nil
  end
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
  table.insert(steps, scheduler.add("shake", shakeTargets, 0, nil, true))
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

  for _, hook in hooks do
    quiet(hook)
  end

  table.clear(hooks)

  -- a shake left here would be applied again, from where its clock stopped,
  -- by the next init
  table.clear(activeShakes)
  table.clear(targetShakes)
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

  -- a target none of the kinds a shake moves shakes nothing, rather than
  -- the camera its row was cleared to mean
  local target: Instance? = attrs.Target

  if target ~= nil and shake_target.kind(target) == nil then
    return
  end

  -- where in its noise a shake on a target starts, drawn from the effect's
  -- seed rather than the vendored module's own generator, so a sequencer's
  -- scrub, which seeds the emit, shows the same shake at the same frame each
  -- time. a camera shake plays only live and keeps the module's own draw
  if target ~= nil then
    const vendored: any = shake
    vendored._timeOffset = lifetime.random(scope):NextNumber(-1e6, 1e6)
  end

  local elapsed = 0

  shake.TimeFunction = function()
    return elapsed
  end

  lifetime.wait(scope, attrs.EmitDelay)

  -- only play shakes the view: a camera shake a scrub reaches does nothing.
  -- one on a target shows where it has the target at the frame scrubbed to
  if target == nil and stilled(scope.clock) then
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
    falloff = if attrs.FalloffEnabled and target == nil then math.max(attrs.FalloffDistance, MIN_FALLOFF) else nil,
    thread = coroutine.running(),
    timeline = scope.clock,
    done = false,
    target = target,
  }

  local list = if target ~= nil then targetShakes else activeShakes

  table.insert(list, active)

  -- a shake cleared before it is done stops with its effect, and one on a
  -- target that nothing else shakes leaves it where its own motion has it
  lifetime.hold(scope, function()
    local index = table.find(activeShakes, active)

    if index then
      table.remove(activeShakes, index)
    end

    index = table.find(targetShakes, active)

    if index then
      table.remove(targetShakes, index)
    end

    if target ~= nil and not shaking(target) then
      shake_target.lift(target)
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
