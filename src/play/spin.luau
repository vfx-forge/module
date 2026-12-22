local clock = require("@mod/clock")
local curve = require("@mod/curve")
local tween = require("@mod/tween")
local reader = require("@mod/reader")
local utility = require("@mod/utility")
local lifetime = require("@mod/lifetime")
local timing_common = require("@mod/common/timing")

-- the Scale row's floor: Model:ScaleTo is invalid at zero or below
local MIN_SCALE = 0.001

local spin: any = nil
local turnOf: (ref: Instance, attrs: any) -> vector = nil :: any

-- the models standing at the end of a turn for the frame that draws it, each
-- by what puts it back at once
const LEAVING: { [Instance]: () -> () } = setmetatable({}, { __mode = "k" }) :: any

local play = {}

function play.emit(ctx: reader.Ctx, attrs: any)
  local ref = ctx.ref :: Model
  local scope = ctx.scope

  const leaving = LEAVING[ref]

  -- it has nothing left to play, so it never drops the emit after it
  if leaving ~= nil then
    leaving()
  end

  if lifetime.lock(scope, ref) or spin.static(attrs, ref) then
    return
  end

  local turn = turnOf(ref, attrs) * utility.DEG_TO_RAD

  local resetDelay = attrs.ResetDelay
  local resetOnFinish = attrs.ResetOnFinish

  local sync = attrs.SyncPosition
  local duration = attrs.SpinDuration

  lifetime.wait(scope, attrs.EmitDelay)

  -- the spin's Speed is the rotation's clock alone, as it was in v2: the scale
  -- and every other lane run SpinDuration on the effect's own clock, which a
  -- handle's speed, a controller and the global speed reach as they reach
  -- the rotation
  const turning = clock.new(scope.clock)

  lifetime.hold(scope, function()
    clock.drop(turning)
  end)

  lifetime.speed(scope, attrs.SpinSpeed, turning)

  local originalPivot = ref:GetPivot()
  local originalScale = ref:GetScale()

  lifetime.rest(scope, ref, originalScale)

  -- the spin ends once both the scale and the rotation have, since a fast
  -- rotation would otherwise release the scale partway
  const ended = lifetime.join(scope)
  const scaled = lifetime.add(ended)

  -- the scale last written: ScaleTo rescales everything in the model, so a
  -- frame the Scale holds on calls nothing, and any other is written however
  -- little it moved
  local written: number? = nil

  -- a queue that stops resolving partway would throw every frame, and a
  -- stepper that throws ends the spin
  const scaling = tween.drive(scope, attrs.Scale, function(v: any)
    if typeof(v) ~= "number" then
      return
    end

    const s = math.max(v, MIN_SCALE)

    if s ~= written then
      written = s
      ref:ScaleTo(s)
    end
  end, nil, scaled)

  -- a scale that never moves calls nothing back
  if scaling == nil then
    scaled()
  end

  local parent = ref:FindFirstAncestorOfClass("Attachment") or ref:FindFirstAncestorWhichIsA("BasePart")

  if resetOnFinish then
    lifetime.hold(scope, function()
      ref:PivotTo(parent and utility.getTransformedOriginExtents(parent) or originalPivot)
      ref:ScaleTo(originalScale)
    end)
  end

  -- where the turn stands, which a synced model keeps following its parent
  -- with once the rotation is done and the scale still runs
  local turned = CFrame.identity
  local done = false
  const rotated = lifetime.add(ended)

  local function base(): CFrame
    return if parent and sync then utility.getTransformedOriginExtents(parent) else originalPivot
  end

  -- a trail starts where it first renders, so a model with one stands at the
  -- start until a trail that opens with the turn has, and makes the whole turn
  -- in the time left
  local held = false
  local start = 0

  tween.play(
    scope,
    curve.new(duration + resetDelay, "linear"),
    function(_, _, elapsed: number)
      if held then
        held = false
        start = if elapsed < duration then elapsed else 0
      end

      local alpha = timing_common.progress(elapsed - start, duration - start)

      local r = turn * alpha
      turned = CFrame.fromOrientation(r.X, r.Y, r.Z)

      ref:PivotTo(base() * turned)
    end,
    scope.depth,
    function()
      done = true
      rotated()
    end,
    turning
  )

  const trailing = ref:FindFirstChildWhichIsA("Trail", true) ~= nil

  -- from the first frame on, past the pose the tween wrote just now
  held = trailing and lifetime.undrawn(scope)

  if parent and sync then
    lifetime.step(scope, function()
      if done then
        ref:PivotTo(base() * turned)
      end
    end, "follow")
  end

  lifetime.awaitJoin(ended)

  -- put back now, a turn with no ResetDelay would never render its end, and a
  -- trail draws only what does
  const unseen = resetOnFinish and duration > 0 and resetDelay <= 0 and lifetime.undrawn(scope)

  if not unseen or not trailing then
    return
  end

  const drawn = lifetime.join(scope)
  const leave = lifetime.add(drawn)

  LEAVING[ref] = leave

  lifetime.hold(scope, function()
    LEAVING[ref] = nil
  end)

  lifetime.step(scope, leave, "wait")
  lifetime.awaitJoin(drawn)
end

function play.bind(module: any, readers: { turnOf: (ref: Instance, attrs: any) -> vector })
  spin = module
  turnOf = readers.turnOf

  return play
end

return play
