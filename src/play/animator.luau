local mods = require("@mod/mods")
local reader = require("@mod/reader")
local utility = require("@mod/utility")
local lifetime = require("@mod/lifetime")
local emitters = require("@root/emitters")
const standing = require("@mod/standing")
const enabled_effects = require("@srv/enabled_effects")

local timing_common = require("@mod/common/timing")

type Run = { stop: (() -> ())?, before: Run?, ended: boolean? }

-- the run each target's property is under, newest emit first: a new run takes
-- the property over and stops the ones before it, so one target property is
-- never driven twice by animators, re-emitted or cloned alike. an entry goes
-- once its run ends, since a run holds its target and a weak key it reaches
-- is never let go
local RUNS = setmetatable({} :: { [Instance]: { [string]: Run } }, { __mode = "k" })

-- the constant runs up: the first tick of a loop or window starts one, and
-- the ticks after it leave it be until a row is edited
const Standing = standing.book(enabled_effects.ticking)

-- a window's clock runs at the Speed row a built-in has, and the animator has none
const UNSCALED = table.freeze({
  value = 1,
  animated = false,
  duration = 0,
  at = function(_: number)
    return 1
  end,
})

-- the instance driven: the Target row, else the parent the way a legacy
-- tween child finds its own
local function targetOf(ref: Instance, attrs: any): Instance?
  if attrs.Target ~= nil then
    return attrs.Target
  end

  return utility.getTarget(ref)
end

-- the effect the animator sits under, past Folders, whose end its end lane
-- is placed against. one in a folder its effect emits as it ends has none:
-- it starts once that end has passed
local function hostOf(ref: Instance): Instance?
  local parent = ref.Parent

  while parent ~= nil and parent:IsA("Folder") do
    if parent.Name == utility.EMIT_ON_FINISH then
      return nil
    end

    parent = parent.Parent
  end

  return parent
end

local function playable(queue: { any }?): { any }?
  if queue == nil or #queue == 0 or mods.inert(queue) then
    return nil
  end

  return queue
end

-- the start lane, and the end lane with the span left to place it against:
-- the host's, less the delay it waited, and none without a host
local function lanesOf(ref: Instance, scope: any, attrs: any): ({ any }?, { any }?, number?)
  if attrs.Property == "" then
    return nil, nil, nil
  end

  local lanes = mods.read(ref, "property", attrs.Property)

  if lanes == nil then
    return nil, nil, nil
  end

  local finish = playable(lanes["end"])
  local span = if finish ~= nil and scope ~= nil then emitters.hostSpan(scope, hostOf(ref)) else nil

  if span == nil then
    finish = nil
  end

  return playable(lanes.start), finish, if span ~= nil then math.max(span - attrs.EmitDelay, 0) else nil
end

-- the seconds a looped start lane with no end lane has to play in: what its
-- host's span leaves after the delay, and none without a host
local function roomOf(ref: Instance, scope: any, attrs: any): number?
  local span = if scope ~= nil then emitters.hostSpan(scope, hostOf(ref)) else nil

  return if span ~= nil then math.max(span - attrs.EmitDelay, 0) else nil
end

-- a run that holds nothing any more hands the property back to the newest
-- run under it still playing
local function letGo(target: Instance, runs: { [string]: Run }, name: string, handle: Run)
  handle.ended = true

  if runs[name] == handle then
    local back = handle.before

    while back ~= nil and back.ended do
      back = back.before
    end

    runs[name] = back
  end

  if next(runs) == nil and RUNS[target] == runs then
    RUNS[target] = nil
  end
end

-- the property driven by a run of this emit, which takes it over from the
-- runs before it once it has written. `after` is called once the run is over
-- or turned down
local function take(target: Instance, name: string, scope: any, queue: { any }, opts: any, after: (() -> ())?): Run
  local runs = RUNS[target]

  if runs == nil then
    runs = {}
    RUNS[target] = runs
  end

  -- the runs before this one, newest first: a run that never wrote still
  -- links the ones under it, so a takeover reaches every one
  local handle: Run = { stop = nil, before = runs[name], ended = false }

  runs[name] = handle

  opts.handle = handle

  -- the runs before this one end only once this one holds the property, so
  -- the target never goes back for a frame in between
  opts.took = function()
    local older = handle.before
    handle.before = nil

    while older ~= nil do
      if older.stop ~= nil then
        older.stop()
      end

      older = older.before
    end
  end

  opts.ended = function()
    letGo(target, runs, name, handle)

    if after ~= nil then
      after()
    end
  end

  emitters.drive(target, "property", name, queue, scope, 1, opts)

  -- a run the driver turned down holds nothing, and hands the property back
  -- to the one before it
  if handle.stop == nil then
    letGo(target, runs, name, handle)

    if after ~= nil then
      after()
    end
  end

  return handle
end

local play = {}

-- the runs up, which a spec reads
play.standing = Standing

-- the engine call, held here so a spec can stand in for it under lune
play.engine = {
  alive = function(inst: Instance): boolean
    return inst:IsDescendantOf(game)
  end,
}

-- a constant run: the start lane over and over while its loop or window runs,
-- then to the end of the cycle playing and the end lane once, chained from
-- where the start lane ends. with no host to fill, a start lane entry naming
-- no duration runs a second, as one with no host does. its start lane is
-- built again as each cycle begins, so its randomizers draw per cycle as one
-- emit's would, its drawn durations and waits too: each cycle lasts as long
-- as its own build reaches. answers
-- whether a run started, and `after` is called once one is over. `up` learns
-- what the run drives and how to stop it
local function constantRun(ctx: reader.Ctx, attrs: any, target: Instance, after: () -> (), up: standing.Up): boolean
  local ref = ctx.ref
  local scope = ctx.scope
  local name = attrs.Property

  if name == "" then
    return false
  end

  local lanes, framed = mods.read(ref, "property", name)

  if lanes == nil then
    return false
  end

  local start, finish = playable(lanes.start), playable(lanes["end"])

  if start == nil and finish == nil then
    return false
  end

  utility.delayFrom(scope, true, attrs.EmitDelay)

  local token = scope.emit

  -- switched off while it waited
  if not enabled_effects.ticking(token) then
    return false
  end

  local ok, current = pcall(function()
    return (target :: any)[name]
  end)

  -- a run restarted over one still playing starts from the property's rest,
  -- not from wherever the run it replaces has it
  const resting = lifetime.resting(target, "property", name)

  if resting ~= nil then
    ok, current = true, resting
  end

  local random = lifetime.random(scope)
  local stated = { value = if ok then current else nil }

  const function build(): any
    return mods.build(ref, "property", name, nil, 1, nil, { start = start }, framed, stated, nil, random)
  end

  local head = if start ~= nil then build() else nil
  local tail = if finish ~= nil
    then mods.build(ref, "property", name, nil, 0, nil, { ["end"] = finish }, framed, stated, nil, random)
    else nil

  local cycle = if head ~= nil then head.reach("start") else 0
  local reach = if tail ~= nil then tail.reach("end") else 0

  -- where the cycle playing began on the driver's clock
  local begun = 0

  -- the next cycle, once the one playing is out. a cycle shorter than a
  -- frame is built again once a frame at most, the cycles the frame skipped
  -- counted at the length of the one that played
  local function advance(elapsed: number)
    if head == nil or not (cycle > 0) or elapsed - begun < cycle then
      return
    end

    begun += cycle * math.floor((elapsed - begun) / cycle)
    head = build()
    cycle = head.reach("start")
  end

  -- where the run stands on the timeline the driver plays: the start lane up
  -- to `cycle`, and past it the end lane over where the start lane ends
  local function at(t: number): any
    local held = if head ~= nil then head.at(math.min(t, cycle)) else stated.value

    if t <= cycle or tail == nil then
      return held
    end

    return tail.at(t - cycle, held)
  end

  local timeline = {
    at = at,
    span = cycle + reach,
    reach = function(lane: string): number
      return if lane == "start" then cycle else 0
    end,
  }

  local wraps = {
    -- a switch off on the very start of a cycle after the first ends there,
    -- and a run with no start lane goes to its end lane at once
    ends = function(elapsed: number): number
      advance(elapsed)

      if not (cycle > 0) or (elapsed == begun and begun > 0) then
        return elapsed
      end

      return begun + cycle
    end,

    cycled = function(elapsed: number, last: number?): (number, boolean)
      if last ~= nil and elapsed >= last then
        const t = cycle + (elapsed - last)

        return t, t >= cycle + reach
      end

      advance(elapsed)

      -- a frame's overshoot past the wrap can outlast a cycle drawn short,
      -- which holds its finish rather than show the end lane for a frame
      return if cycle > 0 then math.min(elapsed - begun, cycle) else 0, false
    end,
  }

  local handle: Run

  up.run = {
    target = target,
    name = name,
    stop = function()
      if handle.stop ~= nil then
        handle.stop()
      end
    end,
  }

  handle = take(target, name, scope, start or {}, {
    rule = if attrs.ResetOnFinish then nil else "keep",
    track = timeline,
    wraps = wraps,

    -- it writes the place's own instance for as long as it is switched on,
    -- which the editor's history never sees, nor the value it puts back
    unrecorded = true,

    running = function()
      return enabled_effects.ticking(token)
    end,

    alive = function()
      return play.engine.alive(target)
    end,
  }, after)

  return handle.stop ~= nil
end

function play.duration(ctx: reader.Ctx, attrs: any)
  local start, finish, span = lanesOf(ctx.ref, ctx.scope, attrs)
  local reach = if start ~= nil then mods.span(start, 1) else 0

  -- beside an end lane the cycles are held to the span, which they never
  -- lengthen
  if finish ~= nil and span ~= nil then
    reach = math.max(reach, span)
  elseif attrs.Loop then
    reach *= timing_common.repeats(reach, attrs.LoopCount, roomOf(ctx.ref, ctx.scope, attrs))
  end

  return attrs.EmitDelay + reach
end

function play.emit(ctx: reader.Ctx, attrs: any)
  local ref = ctx.ref
  local scope = ctx.scope
  local name = attrs.Property
  local target = targetOf(ref, attrs)

  -- an emit of an enabled animator switches it off; the tick's own emits
  -- leave it as it is. the api's emit of one its loop plays never gets here
  -- (enabled_effects.looping): this is a window's, a nested one's, or one no
  -- loop holds
  if attrs.Enabled and not ctx.constant then
    enabled_effects.switch(ref, false)
  end

  if ctx.constant then
    -- the run this one replaces, an edited one of the same loop or another
    -- loop's
    const replaced = Standing.instances[ref]
    const up = standing.claim(Standing, scope.emit, ref)

    if up == nil then
      return
    end

    local freed = false

    const function free()
      if freed then
        return
      end

      freed = true
      standing.down(Standing, up)
    end

    -- a run outlives the tick that starts it and lets go itself once over. a
    -- newer one takes the property over from it as it first writes (take's
    -- `took`), so the property never goes back for a frame in between
    local settled = false

    lifetime.hold(scope, function()
      if not settled then
        free()
      end
    end)

    const started = target ~= nil and constantRun(ctx, attrs, target :: Instance, free, up)

    -- one that starts none stays up with nothing to run, so the loop's later
    -- ticks claim nothing until a row is edited or the loop stops
    if not started then
      up.stop = free
      enabled_effects.stopped(scope.emit, free)
    end

    settled = true

    -- one on the same target and property hands it over as this run first
    -- writes (take's `took`), so it never goes back for a frame. any other
    -- is stopped here: an edit of the Property or Target row, or of the
    -- lanes down to none, would leave it looping beside this one. a loop
    -- switched off while this one waited leaves it to play out
    const old = if replaced ~= nil and replaced ~= up then replaced.run else nil
    const same = started and old ~= nil and old.target == target and old.name == attrs.Property

    if old ~= nil and not same and enabled_effects.ticking(scope.emit) then
      old.stop()
    end

    return
  end

  local start, finish, span = lanesOf(ref, scope, attrs)

  if (start == nil and finish == nil) or target == nil then
    return
  end

  lifetime.wait(scope, attrs.EmitDelay)

  -- a Duration switches the animation on for that long, as Enabled does
  if attrs.EmitDuration > 0 then
    enabled_effects.window(ctx, ctx.effect :: any, attrs.EmitDuration, UNSCALED :: any)

    return
  end

  -- an end lane plays against the span left, so the row is built whole
  local track = nil

  if finish ~= nil and span ~= nil then
    local ok, current = pcall(function()
      return (target :: any)[name]
    end)

    track = mods.track(
      ref,
      "property",
      name,
      nil,
      span,
      nil,
      { value = if ok then current else nil },
      nil,
      lifetime.random(scope)
    )
  end

  -- a looped start lane plays its count of cycles, or with none as many as
  -- fit in its host's span, and beside an end lane never past where that
  -- lane begins. among the children of a piece whose own life is over it
  -- plays once, as one that does not loop
  local cycles, alive = nil, nil
  local repeating = false

  if attrs.Loop and not attrs.Enabled and not scope.emit.cut then
    local room = if track ~= nil then math.max(track.span - track.reach("end"), 0) else roomOf(ref, scope, attrs)
    local capped = track ~= nil

    cycles = function(cycle: number): number
      local count = timing_common.repeats(cycle, attrs.LoopCount, room, capped)

      repeating = count > 1

      return count
    end

    alive = function()
      return play.engine.alive(target)
    end
  end

  local handle = take(target, name, scope, start or {}, {
    rule = if attrs.ResetOnFinish then nil else "keep",
    track = track,
    cycles = cycles,
    alive = alive,
  })

  if handle.stop == nil then
    return
  end

  -- a loop among a piece's children lasts no longer than the piece, which
  -- cuts it as its own life ends. beside an end lane the cycles fit a span
  -- already, and the row plays whole
  if repeating and track == nil and scope.emit.host ~= nil then
    lifetime.loop(scope, handle.stop)
  end
end

return play
