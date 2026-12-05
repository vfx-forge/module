local clock = require("@mod/clock")
local retime = require("@mod/retime")
local rebirth = require("@mod/rebirth")
local lifetime = require("@mod/lifetime")
local scheduler = require("@mod/scheduler")

local numeric_common = require("@mod/common/numeric")

-- the time rows retime scales on an emitter, which a speed above 1 scales here
local TIME_ROWS = retime.PROPERTY_UNITS.ParticleEmitter

-- engine seconds owed that are too few to pay
const OWED_EPSILON = 1e-4

-- the real seconds a frame gives to putting a reel's particles in the air at
-- their age, past which the emitters left wait for the next frame
const SHOW_BUDGET = 0.003

-- an emitter waiting to have its particles put in the air at its reel's
-- time: `show` does it when it can, answering whether it still waits
type Show = {
  gone: boolean,
  queued: boolean,
  show: () -> boolean,
}

type Flight = {
  part: any,
  force: any?,
  linear: Vector3?,
  angular: Vector3?,
  impulse: Vector3?,
  spin: Vector3?,
  launched: Vector3?,
  pushed: number?,
}

local adapters = {}

-- how many adapters hold each emitter's time rows, which is what tells an emit at 1 that another emit retimed them.
-- weak, since an emitter destroyed mid emit takes its count with it
const RETIMING: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any

-- every emitter waiting to be shown, first asked first shown, and the one
-- real step that shows them while any wait
const SHOWS: { Show } = {}
local showing: scheduler.Handle? = nil

-- as many as SHOW_BUDGET allows, and always the first, so one emitter
-- heavier than the whole budget still shows. those left keep their place
const function drain()
  const started = os.clock()
  local kept = 0
  local tried = false

  for i = 1, #SHOWS do
    const each = SHOWS[i]
    local waits = not each.gone

    if waits and (not tried or os.clock() - started < SHOW_BUDGET) then
      const ok, still = pcall(each.show)

      tried = true
      waits = ok and still
    end

    if waits then
      kept += 1
      SHOWS[kept] = each
    else
      each.queued = false
    end
  end

  for i = #SHOWS, kept + 1, -1 do
    SHOWS[i] = nil
  end

  if kept == 0 and showing ~= nil then
    showing:Disconnect()
    showing = nil
  end
end

const function enqueue(entry: Show)
  if entry.queued then
    return
  end

  entry.queued = true
  table.insert(SHOWS, entry)

  if showing == nil then
    showing = scheduler.add("compute", drain, 0, nil, true, clock.REAL)
  end
end

-- how an adapter makes the instances it adds, replaceable so a spec can stand
-- one in
function adapters.create(class: string): any
  return Instance.new(class)
end

local function scaled(v: any, f: number): any
  if typeof(v) == "NumberRange" then
    return NumberRange.new(v.Min * f, v.Max * f)
  end

  return v * f
end

-- what an emitter's TimeScale or time row goes back to once the emits writing
-- it leave, nil while none does, when the emitter's own is the authored
function adapters.authoredOf(obj: any, name: string): any?
  return lifetime.restoreOf(obj, "property", name)
end

-- a particle emitter runs at its TimeScale times the effect's clock: up to 1
-- that is its TimeScale, exact for live particles; above 1 TimeScale rests at
-- 1 and the emitter's time rows take the rest, which reaches new particles
-- only. every write goes through a writer, so of two emits of one emitter
-- the owner's TimeScale and clock are what the emitter runs at, and the last
-- to leave puts the authored back. the rows are joined once the speed is
-- above 1 or another emit holds them, so a lone emit at 1 writes none. under
-- a reel that is not live the engine's time stands still, since the reel's
-- frames run without it, and the TimeScale goes back once it is live again.
-- the engine cannot be stepped, so the seconds the reel's frames move it on
-- while it is not live are owed to the particles and paid on real frames at
-- a TimeScale of at most 1: a scrub forward shows them aged as it went, and
-- a jump arrives late. never more than the longest a particle lives is owed,
-- past which what is in the air no longer changes. what a veiled reel's
-- frames owe is hidden, the emitter's LocalTransparencyModifier at 1, until
-- it is paid, so a jump shows its picture once it stands at its age rather
-- than playing out to it. an emitter whose every particle Forge can draw and
-- place (rebirth.predictable) owes nothing: under a reel its particles are
-- drawn from the effect's seed as it emits, and while the reel is not live
-- the engine emits none, every one alive at the reel's time being put in the
-- air at its age from a copy of its own once the reel stands unveiled, held
-- still, and run on from there once it is live. answers what sets the
-- authored TimeScale and what emits a count of particles
function adapters.particle(
  scope: lifetime.effect,
  obj: any,
  authored: number
): ((authored: number) -> (), (count: number) -> ())
  local timeline = scope.clock
  local reel = timeline.reel

  -- what draws and places the particles, nil off a reel or for an emitter
  -- the engine has to draw for
  const ages = if reel ~= nil and rebirth.predictable(obj)
    then rebirth.new(obj, Random.new(lifetime.seedOf(scope)))
    else nil

  -- a NaN or infinite one falls back to what the emitter has, or to 1
  if not numeric_common.finite(authored) then
    local current = adapters.authoredOf(obj, "TimeScale") or obj.TimeScale

    authored = if numeric_common.finite(current) then current else 1
  end

  local timeScale = lifetime.write(scope, obj, "property", "TimeScale")
  local rows: { [string]: lifetime.writer }? = nil
  local retimedBy = 1

  -- the engine seconds owed to the particles, the TimeScale this real frame
  -- pays them at, and the real time step that pays them while any are owed
  local owed = 0
  local paying = 0
  local payout: scheduler.Handle? = nil

  -- only another adapter's rows: a modifier driving one of them is a writer too, and taking the rows over it wrote
  -- the authored value over every value the modifier drew
  local function held(): boolean
    return (RETIMING[obj] or 0) > 0
  end

  local function apply()
    local still = reel ~= nil and not reel.live
    local total = if still then paying else math.min(authored, 1) * clock.factorOf(timeline)

    lifetime.set(timeScale, math.min(total, 1))

    if ages ~= nil then
      ages.run(math.min(total, 1))
    end

    local by = math.max(total, 1)

    local writers = rows

    if writers ~= nil and by == retimedBy then
      return
    end

    if writers == nil and by == 1 and not held() then
      return
    end

    retimedBy = by

    if writers == nil then
      writers = {}

      for name in TIME_ROWS do
        writers[name] = lifetime.write(scope, obj, "property", name)
      end

      rows = writers
      RETIMING[obj] = (RETIMING[obj] or 0) + 1

      lifetime.hold(scope, function()
        const left = (RETIMING[obj] or 1) - 1

        RETIMING[obj] = if left > 0 then left else nil
      end)
    end

    -- from the rows as authored, never from what the last speed left
    for name, unit in TIME_ROWS do
      local base = adapters.authoredOf(obj, name)

      if base == nil then
        base = obj[name]
      end

      lifetime.set(writers[name], scaled(base, retime.factorOf(unit, by) :: number))
    end
  end

  apply()

  lifetime.hold(scope, clock.watch(timeline, apply))

  local function set(value: number)
    if not numeric_common.finite(value) then
      return
    end

    authored = value
    apply()
  end

  if reel == nil then
    return set, function(count: number)
      obj:Emit(count)
    end
  end

  if ages ~= nil then
    -- waiting to be seen while what the reel's time puts in the air is not
    -- shown yet. a show is drawn in the frame it is made in (measured
    -- 2026-12-05: an Emit at the start of a frame's render steps shows in
    -- that frame), so a host reading this after the frame's render steps sees
    -- a picture that is on screen
    const function watch()
      reel.waiting[ages] = if not reel.live and ages.shown ~= ages.elapsed then "show" else nil
    end

    const function showNow()
      ages.show()
      obj:Clear()
      watch()
    end

    -- on real time and outside the reel, which it shows a frame of, and only
    -- once the reel has moved: what the engine has in the air from a time
    -- the reel was live is Forge's to place again then
    const entry: Show = {
      gone = false,
      queued = false,

      show = function()
        if reel.live or ages.shown == ages.elapsed then
          return false
        end

        if reel.veiled then
          return true
        end

        showNow()

        return false
      end,
    }

    const function ask()
      watch()

      if not reel.live and ages.shown ~= ages.elapsed then
        enqueue(entry)
      end
    end

    lifetime.step(scope, function(deltaTime: number)
      local factor = clock.factorOf(timeline)

      if factor <= 0 then
        return
      end

      ages.flow(deltaTime / factor * math.min(math.min(authored, 1) * factor, 1))
      ask()
    end)

    ask()

    lifetime.hold(scope, function()
      entry.gone = true
      ages.release()
      reel.waiting[ages] = nil
    end)

    -- a pause leaves what the engine has in the air standing as the picture
    -- of the reel's time, and play runs on what was shown last, unless the
    -- reel moved since without showing it
    lifetime.hold(
      scope,
      reel.liveChanged:Connect(function(live: boolean)
        if not live then
          ages.shown = ages.elapsed
        elseif ages.shown ~= ages.elapsed then
          showNow()
        end

        watch()
        apply()
      end)
    )

    return set,
      function(count: number)
        ages.burst(count)

        if reel.live then
          obj:Emit(count)
        end
      end
  end

  -- the writer that hides the emitter while a veiled debt is paid, and the
  -- key it waits to be seen by on the reel meanwhile
  local veil: lifetime.writer? = nil
  const hidden = {}

  const function hide()
    if veil ~= nil then
      return
    end

    const writer = lifetime.write(scope, obj, "property", "LocalTransparencyModifier")

    veil = writer
    reel.waiting[hidden] = "veil"
    lifetime.set(writer, 1)
  end

  const function show()
    const writer = veil

    veil = nil
    reel.waiting[hidden] = nil

    if writer ~= nil then
      lifetime.leave(writer)
    end
  end

  local function stopPaying()
    local handle = payout

    payout = nil
    paying = 0

    if handle ~= nil then
      handle:Disconnect()
    end
  end

  -- on real time and outside the reel, which it pays for. kept out of the
  -- effect's own steps, which the reel would adopt
  local function pay(deltaTime: number)
    if reel.live or owed <= OWED_EPSILON or deltaTime <= 0 then
      owed = 0
      paying = 0
      apply()

      -- paid up, but the reel is still being run on to where it shows
      if veil ~= nil and reel.veiled and not reel.live then
        return
      end

      stopPaying()
      show()

      return
    end

    paying = math.min(owed / deltaTime, 1)
    owed -= paying * deltaTime
    apply()
  end

  lifetime.step(scope, function(deltaTime: number)
    local factor = clock.factorOf(timeline)

    if reel.live or factor <= 0 then
      return
    end

    -- the step's time carries the clock, the engine's at most 1 a second
    local engine = deltaTime / factor * math.min(math.min(authored, 1) * factor, 1)

    owed = math.min(owed + engine, math.max(obj.Lifetime.Max, 0))

    if owed <= OWED_EPSILON then
      return
    end

    if reel.veiled then
      hide()
    end

    if payout == nil then
      payout = scheduler.add("compute", pay, 0, nil, true, clock.REAL)
    end
  end)

  -- what it emits as it joins a veiled reel is at its birth until a frame
  -- owes it its age
  if reel.veiled and not reel.live then
    hide()
    payout = scheduler.add("compute", pay, 0, nil, true, clock.REAL)
  end

  lifetime.hold(scope, function()
    stopPaying()
    reel.waiting[hidden] = nil
  end)

  lifetime.hold(
    scope,
    reel.liveChanged:Connect(function()
      owed = 0
      stopPaying()
      apply()
      show()
    end)
  )

  return set, function(count: number)
    obj:Emit(count)
  end
end

-- a beam's texture scrolls at its TextureSpeed times the effect's clock, so
-- a pause stops it. written at once when the row is animated, the factor is
-- not 1 or the row rests away from the property (a modifier holding one value
-- is not animated, and the copy still wears the property), and on every change
-- of the factor after. under a reel the engine's scroll, which runs on real
-- time, is held at 0 and the offset is placed by hand on each of the reel's
-- frames, where the scroll would stand: the last offset written, less the
-- speed times the clock's time since (measured: an offset falls by
-- TextureSpeed a second, in cycles, and a TextureSpeed of 0 holds it where it
-- is). answers what sets the authored TextureSpeed and what sets the offset
function adapters.beam(
  scope: lifetime.effect,
  obj: any,
  base: number,
  animated: boolean
): ((base: number) -> (), (offset: number) -> ())
  local timeline = scope.clock
  const reel = timeline.reel

  if reel == nil then
    local function apply()
      obj.TextureSpeed = base * clock.factorOf(timeline)
    end

    if animated or clock.factorOf(timeline) ~= 1 or obj.TextureSpeed ~= base then
      apply()
    end

    lifetime.hold(scope, clock.watch(timeline, apply))

    return function(value: number)
      base = value
      apply()
    end, function(offset: number)
      obj:SetTextureOffset(offset)
    end
  end

  local offset = 0
  local scrolled = 0

  obj.TextureSpeed = 0

  lifetime.step(scope, function(deltaTime: number)
    scrolled += base * deltaTime
    obj:SetTextureOffset(offset - scrolled)
  end)

  return function(value: number)
    base = value
  end, function(value: number)
    offset = value
    scrolled = 0
    obj:SetTextureOffset(value)
  end
end

-- a sound plays at its PlaybackSpeed times the effect's clock, tape style, so
-- its pitch follows, and pauses while the clock stands still. answers what
-- sets the authored PlaybackSpeed, and what lets the clock go once the sound
-- is done with
function adapters.sound(scope: lifetime.effect, clone: any, authored: number): ((authored: number) -> (), () -> ())
  local timeline = scope.clock
  local reel = timeline.reel
  local paused = false

  -- a reel that is not live runs without the engine's time, so it pauses too
  local function apply()
    local factor = if reel ~= nil and not reel.live then 0 else clock.factorOf(timeline)

    if factor == 0 then
      -- only what plays is paused, so only that is resumed, a sound that has
      -- ended answers IsPaused too
      if not paused and clone.IsPlaying then
        paused = true
        clone:Pause()
      end

      return
    end

    clone.PlaybackSpeed = authored * factor

    if paused then
      paused = false
      clone:Resume()
    end
  end

  apply()

  local unwatch = clock.watch(timeline, apply)
  local live = if reel ~= nil then reel.liveChanged:Connect(apply) else nil

  local function stop()
    unwatch()

    if live ~= nil then
      live:Disconnect()
    end
  end

  lifetime.hold(scope, stop)

  return function(value: number)
    if not numeric_common.finite(value) then
      return
    end

    authored = value
    apply()
  end,
    stop
end

-- the force that leaves a launched part falling under gravity times the
-- clock's square, the pull a slowed or hurried fall feels. none is made at 1
local function pull(flight: Flight, factor: number)
  local part = flight.part
  local force = flight.force

  if force == nil then
    if factor == 1 then
      return
    end

    local attachment = adapters.create("Attachment")
    attachment.Parent = part

    force = adapters.create("VectorForce")
    force.Attachment0 = attachment
    force.RelativeTo = Enum.ActuatorRelativeTo.World
    force.ApplyAtCenterOfMass = true
    force.Parent = part

    flight.force = force
  end

  force.Force = Vector3.new(0, part.AssemblyMass * workspace.Gravity * (1 - factor * factor), 0)
end

-- debris flies under the engine's physics, which has no time scale: a part is
-- launched at the clock's speed and falls under its square, a change in speed
-- rescales every part in flight, and a pause anchors each one and gives it back
-- its velocity on resume. answers what launches a part with the impulses of a
-- flight at speed 1, and what the effect calls after it writes one's Size
function adapters.debris(
  scope: lifetime.effect
): ((part: any, impulse: Vector3, spin: Vector3) -> (), (part: any) -> ())
  local timeline = scope.clock
  local flights: { Flight } = {}
  local byPart: { [any]: Flight } = {}

  -- the last factor above 0 the parts flew at
  local launched = clock.factorOf(timeline)
  local moving = if launched > 0 then launched else 1

  -- the engine takes an impulse at its next step, so a part is waiting on its
  -- own while its velocity has not moved off what it read once the impulse
  -- was applied, within the frame of the push and the next, whose watcher
  -- call is the first to see a change made in it. past that it is let go,
  -- so a piece come to rest at the velocity it was launched from is not
  -- launched again
  local function waiting(flight: Flight): boolean
    if flight.impulse == nil then
      return false
    end

    if clock.frame - (flight.pushed :: number) <= 1 and flight.part.AssemblyLinearVelocity == flight.launched then
      return true
    end

    flight.impulse = nil
    flight.spin = nil
    flight.launched = nil
    flight.pushed = nil

    return false
  end

  -- an impulse applied now, at the scale of what the part flies at
  local function push(flight: Flight, impulse: Vector3, spin: Vector3)
    local part = flight.part

    part:ApplyImpulse(impulse)
    part:ApplyAngularImpulse(spin)

    flight.impulse = impulse
    flight.spin = spin
    flight.launched = part.AssemblyLinearVelocity
    flight.pushed = clock.frame
  end

  local function apply(factor: number)
    if factor == 0 then
      for _, flight in flights do
        local part = flight.part

        if flight.linear == nil then
          -- an impulse the step has yet to take is lost on an anchored part,
          -- so a part paused before its step keeps it for the resume
          waiting(flight)

          flight.linear = part.AssemblyLinearVelocity
          flight.angular = part.AssemblyAngularVelocity
          part.Anchored = true
        end
      end

      return
    end

    local ratio = factor / moving
    moving = factor

    for _, flight in flights do
      local part = flight.part
      local linear = flight.linear

      if linear ~= nil then
        part.Anchored = false
        part.AssemblyLinearVelocity = linear * ratio
        part.AssemblyAngularVelocity = (flight.angular :: Vector3) * ratio

        flight.linear = nil
        flight.angular = nil

        if flight.impulse ~= nil then
          push(flight, flight.impulse * ratio, (flight.spin :: Vector3) * ratio)
        end
      elseif ratio ~= 1 then
        local before = waiting(flight)

        part.AssemblyLinearVelocity *= ratio
        part.AssemblyAngularVelocity *= ratio

        -- what the step has yet to take is topped up to the new speed
        if before then
          local impulse = flight.impulse :: Vector3
          local spin = flight.spin :: Vector3

          part:ApplyImpulse(impulse * (ratio - 1))
          part:ApplyAngularImpulse(spin * (ratio - 1))

          flight.impulse = impulse * ratio
          flight.spin = spin * ratio
          flight.launched = part.AssemblyLinearVelocity
        end
      end

      pull(flight, factor)
    end
  end

  lifetime.hold(
    scope,
    clock.watch(timeline, function(factor: number)
      apply(factor)
    end)
  )

  -- the engine takes an impulse at its next step, so a velocity read after
  -- one holds none of it: the impulses are scaled themselves, and a part
  -- launched while paused keeps its own for the resume, as an anchored part
  -- takes none
  local function launch(part: any, impulse: Vector3, spin: Vector3)
    local flight: Flight = { part = part }
    local factor = clock.factorOf(timeline)

    table.insert(flights, flight)
    byPart[part] = flight

    if factor == 0 then
      flight.linear = part.AssemblyLinearVelocity * moving
      flight.angular = part.AssemblyAngularVelocity * moving
      flight.impulse = impulse * moving
      flight.spin = spin * moving
      part.Anchored = true

      return
    end

    -- by what the others fly at, which the watcher rescales from, so a
    -- change this frame the watcher has yet to tell keeps every part in step
    if moving ~= 1 then
      part.AssemblyLinearVelocity *= moving
      part.AssemblyAngularVelocity *= moving
    end

    push(flight, impulse * moving, spin * moving)
    pull(flight, moving)
  end

  -- a part whose size the effect has written weighs something else, so the
  -- force that leaves gravity at the clock's square is worked out again
  local function resized(part: any)
    local flight = byPart[part]

    if flight == nil or flight.force == nil or clock.factorOf(timeline) == 0 then
      return
    end

    pull(flight, moving)
  end

  return launch, resized
end

return adapters
