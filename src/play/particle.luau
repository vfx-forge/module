local tween = require("@mod/tween")
local reader = require("@mod/reader")
local utility = require("@mod/utility")
local adapters = require("@mod/adapters")
local lifetime = require("@mod/lifetime")

local timing_common = require("@mod/common/timing")
local numeric_common = require("@mod/common/numeric")

local pool = require("@srv/pool")
local enabled_effects = require("@srv/enabled_effects")

-- the longest a particle can live, as authored even while another emit of
-- the emitter in place has it retimed
local function longestOf(ref: ParticleEmitter): number
  local lifetimeRange = adapters.authoredOf(ref, "Lifetime") or ref.Lifetime

  return lifetimeRange.Max
end

-- the clone an emitter outside the workspace plays on, under a copy of its
-- ancestry that every particle of the same emit shares and the last one frees
local function prepare(ctx: reader.Ctx): ParticleEmitter?
  local ref = ctx.ref :: ParticleEmitter
  local scope = ctx.scope
  local shared = ctx.shared :: reader.Shared

  if ref:IsDescendantOf(workspace) then
    return ref
  end

  local links = {}

  local parent, ancestor = utility.cloneParticleAncestry(ref, shared.ref, function(obj: Instance)
    local link = pool.take(links, obj, true)

    -- a take never places a part, and a link sits where its source does
    if link:IsA("BasePart") then
      (link :: BasePart).CFrame = (obj :: BasePart).CFrame
    end

    return link
  end)

  if not parent then
    lifetime.releasePlain(links)
    return nil
  end

  local held = shared.held[ancestor]

  if held == nil then
    held = {}
    shared.held[ancestor] = held
  end

  for _, release in links do
    table.insert(held, release)
  end

  local clone = pool.take(scope, ref, true) :: ParticleEmitter
  clone.Parent = parent

  if not shared.unc[ancestor] then
    shared.unc[ancestor] = 1
  else
    shared.unc[ancestor] += 1
  end

  lifetime.hold(scope, function()
    shared.unc[ancestor] -= 1

    if shared.unc[ancestor] <= 0 then
      -- every link of the ancestor sits under it until it is released, and a
      -- released one may already be another holder's
      for source, link in shared.ref do
        if link == ancestor or link:IsDescendantOf(ancestor) then
          shared.ref[source] = nil
        end
      end

      lifetime.releasePlain(shared.held[ancestor])
      shared.held[ancestor] = nil
    end
  end)

  return clone
end

local play = {}

-- an emit of an emitter, 3D or 2D, on the instance `place` answers it plays
-- on, nil for none
function play.play(ctx: reader.Ctx, attrs: any, props: any, place: (ctx: reader.Ctx) -> any?)
  local ref = ctx.ref :: any
  local scope = ctx.scope

  local count = attrs.EmitCount
  local duration = attrs.EmitDuration

  -- a duration written without a count is authored too, and plays the burst
  -- of 1 the plugin shows for it
  if count == nil and duration > 0 then
    count = 1
  end

  -- a count the reader could not make a number of, text that spells none,
  -- emits nothing rather than throwing on the compare
  if type(count) ~= "number" or (count <= 0 and duration <= 0) then
    -- what it emits nothing from still has its queues driven, from when it
    -- would have emitted
    if ctx.copied then
      lifetime.wait(scope, attrs.EmitDelay)
      ctx.copied(ref, scope)
    end

    return
  end

  local obj = place(ctx)

  if obj == nil then
    return
  end

  ctx.obj = obj

  -- one switched on to emit by itself (enabled_effects.emitsOver) takes the
  -- burst of the api's own emit over that and stays on, played where it is;
  -- a clone of a template and a host's copy never do. any other emitter left
  -- enabled would emit on its own; one another emit's window holds is that
  -- window's to switch off
  local shared = ctx.shared
  local over = obj == ref and enabled_effects.emitsOver(ref, duration, shared ~= nil and shared.plain)

  if not over and ref.Enabled and lifetime.writing(ref, "property", "Enabled") == 0 then
    ref.Enabled = false
  end

  local useDuration = duration > 0
  local longest = longestOf(ref)

  -- another emit of the emitter in place has written its own TimeScale over
  -- the authored one, which a row resting on the property was read from
  local written = ref.TimeScale
  local kept = adapters.authoredOf(ref, "TimeScale")

  -- a clone has the template's Enabled, so it is switched off before the
  -- window joins, or its restore would be on
  if obj ~= ref then
    obj.Enabled = false
  end

  -- the window holds the emitter on, and the last window to close lets it go.
  -- an emit over the emitter's own emission opens none: its Enabled stays
  -- the author's, and no restore of it may switch the emitter later
  local enabled = if over then nil else lifetime.write(scope, obj, "property", "Enabled")
  local emitted = false

  lifetime.wait(scope, attrs.EmitDelay)

  -- its queues start with the emit, not ahead of the delay
  if ctx.copied then
    ctx.copied(obj, scope)
  end

  if useDuration then
    lifetime.set(enabled, true)
  end

  local timeScale = props.TimeScale
  local authored = timeScale.at(0)

  -- told apart by value only: an attribute equal to what the other emit
  -- wrote reads as the property, and an animated row is left as read
  if kept ~= nil and not timeScale.animated and authored == written then
    authored = kept
  end

  if not numeric_common.finite(authored) then
    local current = adapters.authoredOf(obj, "TimeScale") or obj.TimeScale

    authored = if numeric_common.finite(current) then current else 1
  end

  local setTimeScale, emit = adapters.particle(scope, obj, authored)

  local scaling = if timeScale.animated
    then tween.drive(scope, timeScale, function(v: any)
      if typeof(v) == "number" and numeric_common.finite(v) then
        authored = v
        setTimeScale(v)
      end
    end)
    else nil

  -- what is in the air is wiped only by the last emit playing on the emitter,
  -- since every one that has started holds its TimeScale. one still in its
  -- EmitDelay holds none yet, and wipes nothing. one over the emitter's own
  -- emission wipes that too, so a cancelled burst never hangs in the air; the
  -- emitter, left on, fills again at its Rate
  lifetime.defer(scope, function(cancelled: boolean)
    if cancelled and emitted and lifetime.writing(obj, "property", "TimeScale") <= 1 then
      obj:Clear()
    end
  end)

  emit(count)
  emitted = true

  if useDuration then
    lifetime.wait(scope, duration)
    lifetime.leave(enabled)
  end

  -- the clock carries the speed, so the particles' own time is that times
  -- the TimeScale they were authored at. they are not gone while a scale is
  -- still moving it, and a rate of 0 ends the wait unless one is
  local lasts = timing_common.duration(longest)
  local aged = lifetime.join(scope)
  local counted = lifetime.add(aged)
  local age = 0
  local ageing

  ageing = lifetime.step(scope, function(deltaTime: number)
    local rate = math.min(authored, 1)
    local moving = scaling ~= nil and scaling.Connected
    local stopped = rate <= 0 and not (age > 0 and moving)
    local lived = timing_common.done(age, lasts)

    if (stopped or lived) and not moving then
      ageing:Disconnect()

      -- under a reel that is not live the engine has yet to age what is
      -- still in the air, which the reel's time says is gone
      local reel = scope.clock.reel

      if lived and reel ~= nil and not reel.live and lifetime.writing(obj, "property", "TimeScale") <= 1 then
        obj:Clear()
      end

      counted()
      return
    end

    if not stopped then
      age += deltaTime * rate
    end
  end)

  lifetime.awaitJoin(aged)
end

function play.emit(ctx: reader.Ctx, attrs: any, props: any)
  play.play(ctx, attrs, props, prepare)
end

return play
