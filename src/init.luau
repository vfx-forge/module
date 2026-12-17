-- The license notice is placed inside a string in order for it to be preserved when the code is decompiled
-- Even if the engine retains the entire string in memory, it is under 400 bytes
local _ = [[
VFX Forge emit module
Copyright (c) 2025-2026 Viewport SIA, registration number 40203769599, Latvia.

Licensed under the VFX Forge Developer License 2.0 (LicenseRef-VFX-DL-2.0).
Full text: https://viewport.lv/licenses/vfx-dl-2.0.txt
Contact: info@viewport.lv

Use outside the permissions of that License is not allowed.
This notice must stay in this file, unchanged.
]]

local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local lazy = require("@mod/lazy")
local clock = require("@mod/clock")
local guard = require("@mod/guard")
local logger = require("@mod/logger")
local retime = require("@mod/retime")
local resize = require("@mod/resize")
local recolor = require("@mod/recolor")
local rebirth = require("@mod/rebirth")
local utility = require("@mod/utility")
local adapters = require("@mod/adapters")
local lifetime = require("@mod/lifetime")
local registry = require("@mod/registry")
local scheduler = require("@mod/scheduler")
local attributes = require("@mod/attributes")

-- the plugin reads a sequence folder, finds its items and places them
-- through these
local _ = require("@mod/sequence/tags")
local _ = require("@mod/sequence/place")
local _ = require("@mod/sequence/format")

local player = require("@mod/sequence/player")

local Beam = require("@vfx/beam")
local Mesh = require("@vfx/mesh")
local Spin = require("@vfx/spin")
local Sound = require("@vfx/sound")
local Trail = require("@vfx/trail")
local Bezier = require("@vfx/bezier")
local Screen = require("@vfx/screen")
local Particle = require("@vfx/particle")
local Particle2D = require("@vfx/particle_2d")
local Animator = require("@vfx/animator")
local ForgeMesh = require("@vfx/forge_mesh")
local Controller = require("@vfx/controller")
local Lightning = require("@vfx/lightning")
local ForgeLightning = require("@vfx/forge_lightning")
local Shockwave = require("@vfx/shockwave")
local CameraShake = require("@vfx/camera_shake")
local ShockwaveRing = require("@vfx/shockwave_ring")
local ShockwaveLine = require("@vfx/shockwave_line")
local ShockwaveDebris = require("@vfx/shockwave_debris")

local runtime = require("@srv/runtime")
local containers = require("@srv/containers")

local watch = require("@root/sdk/watch")

local PluginContext = utility.PLUGIN_CONTEXT
local ServerContext = utility.SERVER_CONTEXT

-- `discover` false leaves tagged custom effects to a host that registers them
-- itself, as the plugin does to reload them as they are edited
-- `step`, for a deferred init: called between batches of the place's
-- enabled instances as it reads their kinds, a host's pace step that may
-- wait a frame and answers whether to stop
-- `guard`, for a host whose runtime holds more rights than code that can
-- change what it plays, as the plugin's does beside sandboxed effects: no
-- copy it makes holds a script or a sandbox, and no write it makes reaches a
-- property that code may not write (@mod/guard). the capabilities every such
-- writer holds, or true for Basic alone. once on, it stays on
type params = { discover: boolean?, step: (() -> boolean)?, guard: (boolean | SecurityCapabilities)? }

local api = {}

api.scope = {}
api.setup = false

local warnedScale = false

-- a deferred init's wait for the place's first tagged instance, which the
-- runtime's own listeners take over from as it starts
local waiting: { RBXScriptConnection } = {}

-- the api another copy had filed in shared.vfx when this one took its place,
-- held weakly so a copy that has unloaded is never kept alive by this one
const previous = setmetatable({}, { __mode = "v" })

-- the built-ins register once, when the module loads
registry.register(Beam)
registry.register(Trail)
registry.register(Particle)
registry.register(Particle2D)
registry.register(Spin)
registry.register(Screen)
registry.register(CameraShake)
registry.register(Sound)
registry.register(Shockwave)
registry.register(ShockwaveRing)
registry.register(ShockwaveLine)
registry.register(ShockwaveDebris)
registry.register(Bezier)
registry.register(Lightning)
registry.register(Mesh)
registry.register(ForgeMesh)
registry.register(Controller)
registry.register(Animator)

-- registered last and flagged as a custom effect the runtime ships, so it is classified ahead of the built-ins, its
-- instance plays through its rows alone, and a host lists and adds it as it does a custom effect
registry.register(ForgeLightning, true, true)

local function stopWaiting()
  for _, connection in waiting do
    connection:Disconnect()
  end

  table.clear(waiting)
end

-- deferred, the runtime starts as it loads, in the order init starts it
lazy.onStart("runtime", function(services: any)
  stopWaiting()

  services.pool.init(api.scope)
  services.effects.init(api)
  services.frame_store.init(api.scope)
  services.texture_loader.init(api.scope)
  services.enabled_effects.init(api.scope, services.effects)
end)

local function fileApi()
  if shared.vfx ~= api then
    previous.api = shared.vfx
  end

  shared.vfx = api
end

local function kindOf(obj: Instance): string?
  local module = registry.of(obj)

  return if module ~= nil then module.id else nil
end

-- deferred, nothing loads here: the runtime at the first emit or the first
-- instance tagged after this, each kind at its first emit, and what the
-- place starts with at the host's prepare of each name this answers
local function deferredInit(step: (() -> boolean)?): { string }
  fileApi()

  -- live before anything that can wait: the sound's init may yield (its dock
  -- widget), and an emit in that wait loads the runtime, which starts only
  -- while live. camera_shake's and shockwave_debris' inits are their units'
  -- starts, which run as they load from here
  lazy.begin()

  Sound.init()

  if lazy.loaded("runtime") then
    return lazy.needs(CollectionService:GetTagged(utility.ENABLED_VFX_TAG), 0, kindOf, step)
  end

  for _, tag in { utility.ENABLED_VFX_TAG, utility.TEXTURE_LOAD_TAG } do
    table.insert(
      waiting,
      CollectionService:GetInstanceAddedSignal(tag):Connect(function()
        runtime()
      end)
    )
  end

  return lazy.needs(
    CollectionService:GetTagged(utility.ENABLED_VFX_TAG),
    #CollectionService:GetTagged(utility.TEXTURE_LOAD_TAG),
    kindOf,
    step
  )
end

function api.init(params: params?)
  const rights = if params ~= nil then params.guard else nil

  if rights ~= nil and rights ~= false then
    guard.engage(if rights == true then nil else rights)
  end

  if api.setup then
    return
  end

  if ServerContext then
    task.spawn(function()
      local done = false
      local tries = 0

      local lastErr

      repeat
        tries += 1

        local ok, err = pcall(utility.setCollisionGroups, utility.COLLISION_GROUPS)

        done = ok
        lastErr = err

        if not done then
          task.wait(tries)
        end
      until done or tries >= 5

      if not done then
        logger.warn(
          `couldn't register necessary collision groups after {tries} tries with the last error being: {lastErr}`
        )
      end
    end)
  end

  api.setup = true

  if params == nil or params.discover ~= false then
    watch.start()
  end

  if RunService:IsServer() and not PluginContext then
    return
  end

  scheduler.start()

  if lazy.deferred() then
    return deferredInit(if params ~= nil then params.step else nil)
  end

  local services = runtime()

  services.pool.init(api.scope)

  fileApi()

  -- init services
  services.effects.init(api)

  -- before the loader, which warms every tagged instance inside its own init
  services.frame_store.init(api.scope)
  services.texture_loader.init(api.scope)
  services.enabled_effects.init(api.scope, services.effects)

  -- init effects
  Sound.init()
  CameraShake.init()
  ShockwaveDebris.init()
end

function api.deinit()
  if not api.setup then
    return
  end

  api.setup = false

  -- a newer copy, as the plugin's next version loads, can start before this
  -- one unloads, and keeps what it filed. a copy this one took the place of
  -- that still runs, as one whose replacement failed to start does, gets it
  -- back
  if shared.vfx == api then
    const back = previous.api

    shared.vfx = if type(back) == "table" and back.setup == true then back else nil
  end

  previous.api = nil

  watch.stop()

  if RunService:IsServer() and not PluginContext then
    return
  end

  stopWaiting()

  -- nothing of the runtime's to stop before it has loaded, and everything
  -- after, a start that threw half way included: what it started before the
  -- throw (the reset, a live emit, a loop) is torn down as any other's
  local services = lazy.module("runtime")

  -- the live emits are cleared first, while the pool their parts go back to
  -- still stands, a loop's ticks among them
  if services then
    services.effects.deinit()
    services.enabled_effects.clear()
  end

  utility.cleanupScope(api.scope)

  if services then
    services.mover.clear()
  end

  -- after every effect has let its copies go, so none is left frozen in the
  -- place with its particles
  rebirth.stop()

  Sound.deinit()
  CameraShake.deinit()
  ShockwaveDebris.deinit()

  -- a later init starts again what is loaded
  lazy.finish()

  -- after the shake has put the camera back, and before the plugin unloads, so
  -- no effect resumes into what is torn down
  scheduler.stop()

  local cleanupObjects = CollectionService:GetTagged(utility.CLEANUP_TAG)

  for _, obj in cleanupObjects do
    obj:Destroy()
  end

  -- last, with everything above let go, so what a teardown missed goes with it
  containers.clear()
end

local function fullEmit(depth: number, ...: any)
  if not api.setup then
    logger.error("not initialized")
  end

  return runtime().effects.emit(depth, ...)
end

-- a leading number was the old scale argument, which never reached an effect
function api.emit(...: any)
  if type((...)) ~= "number" then
    return fullEmit(0, ...)
  end

  if not warnedScale then
    warnedScale = true
    logger.warn("the scale argument was removed from emit and is ignored, pass the instances alone")
  end

  return fullEmit(0, select(2, ...))
end

function api.emitWithDepth(depth: number, ...: Instance)
  return fullEmit(depth, ...)
end

-- every effect under the instances whose module has a prepare makes ready
-- what its next emit there would wait for, and nothing plays. it never yields,
-- and costs next to nothing where no registered effect prepares. an emit's
-- options table after the instances is taken and not read
function api.prepare(...: any)
  if not api.setup then
    logger.error("not initialized")
  end

  return runtime().effects.prepare(...)
end

-- the seconds of one frame an emit may spend starting its effects before the
-- rest wait for the next frame; nil or 0 starts every effect in the call
function api.setBudget(seconds: number?)
  if seconds ~= nil and (type(seconds) ~= "number" or seconds ~= seconds or seconds < 0 or seconds == math.huge) then
    logger.warn(`setBudget takes a finite number of seconds or nil, not {seconds}`)
    return
  end

  runtime().effects.budget = seconds
end

function api.getBudget(): number?
  return runtime().effects.budget
end

-- the textures (one map of one frame) the authored frame sets of mesh effects may
-- keep parked at once; the least recently played sets are let go first
function api.setFrameBudget(textures: number)
  if type(textures) ~= "number" or textures ~= textures or textures < 0 or textures == math.huge then
    logger.warn(`setFrameBudget takes a finite number of textures of 0 or more, not {textures}`)
    return
  end

  runtime().frame_store.setBudget(textures)
end

function api.getFrameBudget(): number
  return runtime().frame_store.getBudget()
end

function api.cacheAttributes(obj: Instance, shallow: boolean)
  if utility.SERVER_CONTEXT then
    logger.error("attributes can only be cached in a client-side context")
  end

  if not obj:IsDescendantOf(ReplicatedStorage) then
    logger.error("attributes can only be cached for VFX inside ReplicatedStorage")
  end

  attributes.cache(obj)

  if shallow then
    return
  end

  for _, v in obj:GetDescendants() do
    attributes.cache(v)
  end
end

function api.restoreAttributes(obj: Instance, shallow: boolean?)
  if utility.SERVER_CONTEXT then
    logger.error("attributes can only be restored in a client-side context")
  end

  attributes.restore(obj)

  if shallow then
    return
  end

  for _, v in obj:GetDescendants() do
    attributes.restore(v)
  end
end

type EnableOptions = { reel: scheduler.Reel?, seed: number?, clock: clock.Clock? }

-- the emit that holds an emitter switched on under a reel or a clock, whose
-- TimeScale follows that clock (and stands still while a reel is not live),
-- until it is switched again
local HELD: { [Instance]: lifetime.emit } = {}

-- an emitter or beam a custom effect classifies is that effect's, switched
-- through its row like any other. an emitter switched on here wears the tag
-- that says it emits by itself, so an emit plays over it and leaves it on
-- (enabled_effects.emitsOver), and switched off it loses it. tags replicate,
-- so a server's enable counts for a client's emit
local function setEnabled(obj: Instance, enabled: boolean, options: EnableOptions?)
  local module = registry.of(obj)

  if module == Particle or module == Particle2D then
    local held = HELD[obj]

    if held ~= nil then
      HELD[obj] = nil
      lifetime.clear(held)
    end

    (obj :: any).Enabled = enabled

    if enabled then
      obj:AddTag(utility.ENABLED_VFX_TAG)
    else
      obj:RemoveTag(utility.ENABLED_VFX_TAG)
    end

    local reel = if options ~= nil then options.reel else nil
    local above = if reel ~= nil then reel.clock elseif options ~= nil then options.clock else nil

    if enabled and above ~= nil and module == Particle then
      local emit = lifetime.emit(nil, above, (options :: EnableOptions).seed)
      local fx = lifetime.effect(emit, 0, nil)

      adapters.particle(fx, obj, (obj :: any).TimeScale)
      HELD[obj] = emit

      -- a copy destroyed while still on takes its hold with it
      lifetime.hold(
        fx,
        obj.Destroying:Connect(function()
          if HELD[obj] == emit then
            HELD[obj] = nil
          end

          lifetime.clear(emit)
        end)
      )
    end

    return
  end

  -- a beam that stores the Enabled row is a constant one, switched as a mesh
  -- is; any other keeps the engine's own switch
  if module == Beam and attributes.get(obj, "Enabled", nil :: boolean?) == nil then
    (obj :: any).Enabled = enabled
    return
  end

  runtime().enabled_effects.switch(obj, enabled, options)
end

-- switched on under a reel, each loop under `obj` ticks only in its frames,
-- under a clock at that clock's speed (a reel wins over a clock), each drawing
-- from a seed of its own drawn from `options.seed`
function api.enable(obj: Instance, options: EnableOptions?)
  local reel = if options ~= nil then options.reel else nil
  local timeline = if options ~= nil then options.clock else nil
  local seeds = if options ~= nil and options.seed ~= nil then Random.new(options.seed) else nil

  local function optionsOf(): EnableOptions?
    if reel == nil and timeline == nil and seeds == nil then
      return nil
    end

    return {
      reel = reel,
      seed = if seeds ~= nil then seeds:NextInteger(1, 2 ^ 31 - 1) else nil,
      clock = timeline,
    }
  end

  setEnabled(obj, true, optionsOf())

  for _, v in obj:GetDescendants() do
    setEnabled(v, true, optionsOf())
  end
end

function api.disable(obj: Instance)
  setEnabled(obj, false)

  for _, v in obj:GetDescendants() do
    setEnabled(v, false)
  end
end

function api.retime(factor: number, ...: Instance)
  retime.batch(factor, ...)
end

function api.resize(factor: number, ...: Instance)
  resize.batch(factor, ...)
end

function api.recolor(color: Color3, mode: "replace" | "multiply", ...: Instance)
  recolor(color, mode, ...)
end

-- a sequence the sequencer exported, read once, played on a client with Play
function api.sequence(folder: Instance)
  return player.new(folder, api)
end

-- what is registered, built-in and custom, to read and never to change
api.effects = table.freeze({
  list = function()
    return registry.list()
  end,

  get = function(id: string)
    return registry.get(id)
  end,
})

function api.setSpeed(speed: number)
  clock.setGlobalSpeed(clock.checked(speed, "setSpeed"))
end

-- the speed set, which a pause leaves as it is
function api.getSpeed()
  return clock.global.speed
end

function api.pause()
  clock.setGlobalPaused(true)
end

function api.resume()
  clock.setGlobalPaused(false)
end

function api.isPaused()
  return clock.global.paused
end

-- the global speed times every Global controller, whether paused or not
function api.getEffectiveSpeed()
  return clock.effective()
end

api.SpeedChanged = clock.speedChanged
api.PausedChanged = clock.pausedChanged

-- the value ForgeVFX would write to a property, read in place of having it
-- written until the hook disconnects. the current camera's CFrame is the
-- camera shake's
function api.hookProperty(obj: Instance, property: string)
  if obj == workspace.CurrentCamera and property == "CFrame" then
    return CameraShake.hook()
  end

  return lifetime.hook(obj, "property", property)
end

function api.hookAttribute(obj: Instance, name: string)
  return lifetime.hook(obj, "attribute", name)
end

return api
