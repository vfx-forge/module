local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local attr = require("@mod/attributes")
local clock = require("@mod/clock")
local reader = require("@mod/reader")
local utility = require("@mod/utility")
local emitters = require("@root/emitters")
local lifetime = require("@mod/lifetime")
local registry = require("@mod/registry")
local scheduler = require("@mod/scheduler")
local numeric_common = require("@mod/common/numeric")

local enabled_effects = {}

-- every instance whose passive loop runs, to what the loop holds, to the
-- module it ticks, to what starts its ticks once it sits where it may run, and
-- to the signals that follow it in and out of there and see it destroyed
local Loops: { [Instance]: { any } } = {}
local Ticks: { [Instance]: registry.Module } = {}
local Wakes: { [Instance]: () -> () } = {}
local Moves: { [Instance]: { any } } = {}

-- the reel or the clock and the seed an instance was switched on under, which
-- its loop ticks in and draws from, until it is switched off
export type Options = { reel: scheduler.Reel?, seed: number?, clock: clock.Clock? }

local Under: { [Instance]: Options } = {}

-- the token an instance's loop last started its ticks under
local Current: { [Instance]: lifetime.emit } = setmetatable({}, { __mode = "k" }) :: any

-- every token a loop started whose ticks may still be playing. a loop that
-- stops lets its ticks play out, so its token is kept until they have, and a
-- teardown clears what is left: nothing else would end a tick once its host's
-- threads are gone, and its bolts or parts would stay in the place for good
local Tokens: { [lifetime.emit]: true } = {}

-- the token of every loop and window still starting ticks, which a tick that
-- stands until its loop stops reads
local Ticking: { [lifetime.emit]: true } = setmetatable({}, { __mode = "k" }) :: any

local service: any = nil

-- the emit every tick of a passive loop is an effect of, never sealed: it lives
-- as long as the instance stays enabled, and finished ticks take themselves out
-- of it. its ticks hang from a reel's clock, else from `above`, else from the
-- global clock, and rank under a one-shot emit's at the same priority
function enabled_effects.token(reel: scheduler.Reel?, seed: number?, above: clock.Clock?): lifetime.emit
  local token = lifetime.emit(nil, if reel ~= nil then reel.clock else above, seed)

  token.constant = true

  return token
end

-- what runs once a token's loop or window stops ticking
local Stopping: { [lifetime.emit]: { () -> () } } = setmetatable({}, { __mode = "k" }) :: any

-- whether the loop or window whose token this is still starts ticks
function enabled_effects.ticking(token: lifetime.emit): boolean
  return Ticking[token] == true
end

-- `fn` once the token's loop or window stops ticking, at once if it has
function enabled_effects.stopped(token: lifetime.emit, fn: () -> ())
  if Ticking[token] == nil then
    fn()
    return
  end

  const waiting = Stopping[token]

  if waiting == nil then
    Stopping[token] = { fn }
  else
    table.insert(waiting, fn)
  end
end

const function stopTicking(token: lifetime.emit)
  Ticking[token] = nil

  const waiting = Stopping[token]

  if waiting == nil then
    return
  end

  Stopping[token] = nil

  for _, fn in waiting do
    task.spawn(fn)
  end
end

-- what an enabled instance runs every frame: a tick each `1 / Rate` seconds of
-- the token's clock, the first at once, and none while that clock stands still.
-- the seconds count from the frame after a tick, the one its pieces start to
-- age on, so a piece that lives 1/Rate ends on the frame the next tick spawns
-- the one that takes over from it. a window's ticks are told how far into it
-- each fired
function enabled_effects.ticker(
  obj: Instance,
  module: registry.Module,
  token: lifetime.emit,
  effectsService: any,
  windowed: boolean?
)
  -- an unwritten Rate is the row's own default, the one the plugin shows; 5 for a module with no such row
  const row = module.attributes and module.attributes.Rate
  const fallback = if row ~= nil and type(row.default) == "number" then row.default else 5

  local waited = math.huge
  local age = 0

  return function(deltaTime: number)
    local rate = attr.get(obj, "Rate", fallback)
    local factor = clock.factorOf(token.clock)

    if factor <= 0 then
      return
    end

    waited += deltaTime * factor
    age += deltaTime * factor

    -- past the interval, not on it: a Lifetime is kept in single precision,
    -- so one of 1/20 outlives an interval of 1/20 by a hair, and a tick on
    -- frames that add up to the interval exactly drew two pieces at once
    if waited <= 1 / rate then
      return
    end

    waited = 0

    local emitScope = lifetime.effect(token, 0, effectsService)

    if windowed then
      emitScope.windowAt = age
    end

    lifetime.run(emitScope, function(scope)
      emitters.dispatch(obj, scope, { unc = {}, ref = {}, held = {} }, module, true)
    end)
  end
end

-- an EmitDuration emit's window: an emit of its own under the effect's, so the
-- handle's speed, pause, priority and clear reach it and its ticks, ticking
-- every `1 / Rate` seconds of its clock for `duration` seconds of the
-- effect's, then waited on until its last tick has ended. its Speed row is
-- its clock's, which its ticks hang from, never a tick's own
function enabled_effects.window(ctx: reader.Ctx, module: registry.Module, duration: number, speed: reader.Track)
  local scope = ctx.scope
  local window = lifetime.emit(scope.emit, scope.clock, lifetime.seedOf(scope))

  -- a window's ticks rank as a one-shot emit's, wherever the emit that
  -- opened it came from
  window.constant = false

  -- a clear of the emit reaches the window through the tree; a kill of this
  -- effect alone does not, so it takes the window's ticks with it
  lifetime.defer(scope, function(cancelled: boolean)
    if cancelled then
      lifetime.clear(window)
    end

    stopTicking(window)
    lifetime.seal(window)
  end)

  Ticking[window] = true
  lifetime.speed(scope, speed, window.clock)

  local tick = enabled_effects.ticker(ctx.ref, module, window, scope.effects, true)
  local handle: scheduler.Handle
  local spawning = true

  -- on real time, since the ticker counts the window's clock itself, and at
  -- the end of the frame as a passive loop's ticks are: run in the compute
  -- half, a tick's pieces aged a frame its interval never counted, and each
  -- ended a frame before the tick that took over from it
  local ticks = scheduler.add("emit", function(deltaTime: number)
    if spawning then
      tick(deltaTime)
    end
  end, 0, scope, false, clock.REAL)

  -- at depth 0 after the Speed ramp. the halt watch outlives the spawning,
  -- since the ramp keeps stepping while the last ticks play out. a wait of a
  -- tick sees the halt on the next frame, a timer in this one
  handle = scheduler.add("compute", function()
    if not window.clock.halted then
      return
    end

    handle:Disconnect()
    ticks:Disconnect()

    -- the Speed came to rest at 0: what is still playing ends the way a
    -- halted effect's timers end, its nested emits still running out
    for _, fx in window.effects do
      fx.clock.halted = true
    end
  end, 0, scope, false, clock.REAL)

  lifetime.hold(scope, handle)
  lifetime.hold(scope, ticks)

  -- the first tick as the window opens, so one shorter than a frame still
  -- spawns it
  tick(0)

  lifetime.wait(scope, duration)

  spawning = false
  stopTicking(window)
  lifetime.seal(window)
  lifetime.await(window)
  handle:Disconnect()
  ticks:Disconnect()
end

-- whether the instance sits where its passive loop may run, and the signals that
-- tell it moved and that it is gone for good. a spec stands its own in, since
-- lune has neither
function enabled_effects.placed(obj: Instance)
  return obj:IsDescendantOf(workspace) or (obj.Parent ~= nil and obj.Parent:HasTag("AllowEmitting"))
end

function enabled_effects.moved(obj: Instance, callback: () -> (), destroyed: () -> ())
  return { obj.AncestryChanged:Connect(callback), obj.Destroying:Connect(destroyed) } :: { any }
end

-- the looping modules whose api emit still plays over a running loop, as
-- each did before the rule below. forge_lightning never switched its loop
-- off, so an emit of one struck once more beside it; add
-- `forge_lightning = true` here to keep that
local EMITS_OVER_LOOP: { [string]: boolean } = {}

-- whether a plain emit leaves the instance alone, its passive loop playing on
-- (owner, 2026-11-28: "emit should probably ignore Enabled - but not on
-- particles"): a built-in looping module's instance whose loop plays it,
-- tagged or switched on by api.enable and sitting where a loop may run, whose
-- Enabled reads true as its loop reads it and that has no EmitDuration window
-- to open. a template kept where no loop runs plays its emit as before. a
-- particle is no looping module, so it emits as it always has; a custom
-- effect's emit is its author's to decide
function enabled_effects.looping(obj: Instance, module: registry.Module?): boolean
  if module == nil or not module.constant or registry.isCustom(module) or EMITS_OVER_LOOP[module.id] then
    return false
  end

  if Loops[obj] == nil and not obj:HasTag(utility.ENABLED_VFX_TAG) then
    return false
  end

  const window = numeric_common.number(attr.get(obj, "EmitDuration", 0)) or 0

  if attr.get(obj, "Enabled", true) ~= true or window > 0 then
    return false
  end

  return enabled_effects.placed(obj)
end

-- whether an emit of a particle emitter playing in place adds its burst over
-- what the emitter emits by itself and leaves it on (owner, 2026-11-29:
-- "switch particles off only if the plugin emits them through the emit
-- button ... figure out the best solution"). the tag is the intent: VFX Forge
-- and api.enable tag an emitter they switch on, as they tag a looping mesh,
-- while one on only by Roblox's default, as every new emitter is, has no tag
-- and is switched off for its emit as before. only the api's own emit
-- (`plain`) plays over one, as only it leaves a loop to its loop: a nested
-- emit plays a host's copy, which carries the template's tag, and switches
-- it off as always. an EmitDuration emit opens its window and leaves the
-- emitter off at its end, as before, and one such window holding the emitter
-- on is no emission of its own to play over. the tag starts no loop on an
-- emitter: the particle module is not `constant`, so `add` passes it by
function enabled_effects.emitsOver(obj: Instance, duration: number, plain: boolean?): boolean
  return plain == true
    and duration <= 0
    and (obj :: any).Enabled == true
    and obj:HasTag(utility.ENABLED_VFX_TAG)
    and lifetime.writing(obj, "property", "Enabled") == 0
end

-- the loop taken off an instance that left where it may run; the signal that
-- brings it back stays
local function stop(obj: Instance)
  local loop = Loops[obj]

  if loop then
    utility.cleanupScope(loop)
  end

  Loops[obj] = nil
  Ticks[obj] = nil
  Wakes[obj] = nil
end

-- the instance's passive loop, started once: it ticks while Enabled is true and
-- the instance sits where it may run, the tag listener's path and api.enable's
function enabled_effects.add(obj: Instance)
  if Loops[obj] ~= nil or service == nil then
    return
  end

  local module = registry.of(obj)

  if module == nil or not module.constant then
    return
  end

  local tempScope = {} :: { any }
  local loop = { tempScope } :: { any }

  Loops[obj] = loop
  Ticks[obj] = module

  if Moves[obj] == nil then
    Moves[obj] = enabled_effects.moved(obj, function()
      if not enabled_effects.placed(obj) then
        stop(obj)
        return
      end

      local wake = Wakes[obj]

      if wake then
        wake()
      else
        enabled_effects.add(obj)
      end
    end, function()
      enabled_effects.remove(obj)
    end)
  end

  local function onEnabled(enabled: boolean?)
    if enabled == nil then
      enabled = attr.get(obj, "Enabled", true)
    end

    -- already ticking, or nowhere it may tick yet
    if enabled and (next(tempScope) ~= nil or not enabled_effects.placed(obj)) then
      return
    end

    utility.cleanupScope(tempScope)

    if not enabled then
      return
    end

    for token in Tokens do
      if #token.effects == 0 and #token.children == 0 then
        Tokens[token] = nil
      end
    end

    local under = Under[obj]
    local reel = if under ~= nil then under.reel else nil
    local token =
      enabled_effects.token(reel, if under ~= nil then under.seed else nil, if under ~= nil then under.clock else nil)

    Tokens[token] = true
    Current[obj] = token

    local tick = enabled_effects.ticker(obj, module, token, service)

    -- in the scheduler's frame, after every step of the pieces already up:
    -- a plain RenderStepped connection ran before or after that frame in an
    -- order the engine never promises, and run before it the pieces a tick
    -- spawned took a frame of life their interval never counted, so each
    -- ended a frame ahead of the tick that took over from it. kept running
    -- through a throw, as the connection was. under a reel, or a given clock
    -- hanging below one, it steps on the reel's own clock, since the ticker
    -- counts the token's itself
    local within = token.clock.reel
    local ticks = scheduler.add("emit", tick, 0, nil, true, if within ~= nil then within.clock else nil)

    Ticking[token] = true
    table.insert(tempScope, function()
      ticks:Disconnect()
      stopTicking(token)
    end)
  end

  Wakes[obj] = onEnabled

  table.insert(loop, attr.observe(obj, "Enabled", onEnabled))

  onEnabled()
end

-- the instance's passive loop gone for good, and the signal that would bring it
-- back with it
function enabled_effects.remove(obj: Instance)
  stop(obj)

  Under[obj] = nil

  local moves = Moves[obj]

  if moves then
    utility.cleanupScope(moves)
    Moves[obj] = nil
  end
end

-- the module a loop on the instance should tick now, or nil
local function wanted(obj: Instance): registry.Module?
  local module = registry.of(obj)

  return if module ~= nil and module.constant then module else nil
end

-- every loop restarted whose instance now classifies as another module, and
-- every tagged instance with none started, after the registry changed under
-- them, as a custom effect's load, reload or removal does
function enabled_effects.resync()
  if service == nil then
    return
  end

  local stale = {}

  for obj, module in Ticks do
    if wanted(obj) ~= module then
      table.insert(stale, obj)
    end
  end

  for _, obj in CollectionService:GetTagged(utility.ENABLED_VFX_TAG) do
    if Loops[obj] == nil and wanted(obj) ~= nil then
      table.insert(stale, obj)
    end
  end

  for _, obj in stale do
    enabled_effects.remove(obj)
    enabled_effects.add(obj)
  end
end

-- the options a loop runs under, nil for none that change how it ticks
local function termsOf(options: Options?): Options?
  if options == nil or (options.reel == nil and options.seed == nil and options.clock == nil) then
    return nil
  end

  return options
end

local function sameTerms(given: Options?, was: Options?): boolean
  if given == nil or was == nil then
    return given == was
  end

  return given.reel == was.reel and given.seed == was.seed and given.clock == was.clock
end

-- a lightning, bezier or mesh instance's passive loop starts and stops with the
-- switch, tagged or not, and in Studio's edit mode the tag follows it so the
-- place saves as it was left. switched off in a running game, a tagged instance
-- keeps its tag and its loop record, so Enabled set back on resumes it; an
-- untagged one has its record removed. switched on with a reel, its loop
-- ticks only in that reel's frames, with a clock at that clock's speed, and
-- draws from `options.seed`
function enabled_effects.switch(obj: Instance, enabled: boolean, options: Options?)
  attr.set(obj, "Enabled", enabled)

  -- a cached instance's listeners hear nothing from the write itself
  if attr.isCached(obj) then
    attr.trigger(obj, "Enabled", enabled)
  end

  local module = registry.of(obj)

  if module == nil or not module.constant then
    return
  end

  if not enabled then
    if not RunService:IsRunning() then
      utility.untag(obj, module)
      enabled_effects.remove(obj)
    elseif not obj:HasTag(utility.ENABLED_VFX_TAG) then
      enabled_effects.remove(obj)
    end

    return
  end

  local was = Under[obj]
  local given = termsOf(options)
  local same = sameTerms(given, was)

  -- a loop already running under other terms starts again under these
  if not same then
    stop(obj)
  end

  Under[obj] = given

  if not RunService:IsRunning() then
    obj:AddTag(utility.ENABLED_VFX_TAG)
  end

  enabled_effects.add(obj)
end

-- the instance's loop ticked under a reel and drawn from a seed, or back on
-- the global frame with nil, as switch does but with no write to the
-- instance: neither its Enabled nor its tag, which a host that only borrows
-- a loop the place runs (the sequencer's preview) has to leave as it found
-- them. a loop running under other terms starts again under these, and one
-- not running yet starts under them when it does
function enabled_effects.borrow(obj: Instance, options: Options?)
  local was = Under[obj]
  local given = termsOf(options)
  local same = sameTerms(given, was)

  if same then
    return
  end

  Under[obj] = given

  -- what the loop has in the air ran on the old terms' time, and goes with
  -- them rather than playing out beside the new ticks
  local token = Current[obj]

  if token ~= nil then
    Current[obj] = nil
    Tokens[token] = nil
    lifetime.clear(token)
  end

  if Loops[obj] == nil then
    return
  end

  stop(obj)
  enabled_effects.add(obj)
end

-- every tick still playing ended, as a cleared emit is: what it holds is let
-- go and its pieces go back while the pool still stands
function enabled_effects.clear()
  for token in table.clone(Tokens) do
    lifetime.clear(token)
  end

  table.clear(Tokens)
end

function enabled_effects.init(scope: { any }, effects_service: any)
  service = effects_service

  for _, obj in CollectionService:GetTagged(utility.ENABLED_VFX_TAG) do
    enabled_effects.add(obj)
  end

  table.insert(scope, CollectionService:GetInstanceAddedSignal(utility.ENABLED_VFX_TAG):Connect(enabled_effects.add))
  table.insert(
    scope,
    CollectionService:GetInstanceRemovedSignal(utility.ENABLED_VFX_TAG):Connect(enabled_effects.remove)
  )

  table.insert(scope, function()
    for obj in Loops do
      enabled_effects.remove(obj)
    end

    for obj in Moves do
      enabled_effects.remove(obj)
    end

    service = nil
  end)
end

return enabled_effects
