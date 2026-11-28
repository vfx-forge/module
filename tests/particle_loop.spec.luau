local harness = require("@tests/harness")
local utility = require("@mod/utility")
local effects = require("@srv/effects")
local emitters = require("@root/emitters")
local lifetime = require("@mod/lifetime")
local registry = require("@mod/registry")
local scheduler = require("@mod/scheduler")
local enabled_effects = require("@srv/enabled_effects")
local particle = require("@root/play/particle")
local test, expect = harness.test, harness.expect

local NumberRange = harness.datatypes.NumberRange

-- a plain table answering what the runtime asks of an emitter, since lune's
-- ParticleEmitter has no Emit. `tagged` gives it the tag VFX Forge and
-- api.enable put on one they switch on
local function emitter(enabled: boolean, tagged: boolean): any
  local attributes = {}
  local tags = { [utility.ENABLED_VFX_TAG] = if tagged then true else nil }
  local obj = {
    ClassName = "ParticleEmitter",
    Enabled = enabled,
    TimeScale = 1,
    Lifetime = NumberRange.new(0.2, 0.2),
    emitted = {},
    cleared = 0,
  } :: any

  function obj:IsA(class: string)
    return class == "ParticleEmitter" or class == "Instance"
  end

  function obj:HasTag(tag: string)
    return tags[tag] == true
  end

  function obj:Emit(count: number)
    table.insert(obj.emitted, count)
  end

  function obj:Clear()
    obj.cleared += 1
  end

  function obj:GetAttribute(name: string)
    return attributes[name]
  end

  function obj:SetAttribute(name: string, value: any)
    attributes[name] = value
  end

  function obj:GetAttributes()
    return table.clone(attributes)
  end

  function obj:GetDescendants()
    return {}
  end

  return obj
end

local function still(at: number)
  return {
    animated = false,
    value = at,
    at = function()
      return at
    end,
  }
end

-- the api's own emit hands its dispatches this, as effects' emitInto does
local function plainShared(): any
  return { unc = {}, ref = {}, held = {}, plain = true }
end

-- an emit of `ref`, played on what `place` answers: the emitter itself, as one
-- in the workspace plays, unless a clone is given, as a template's does.
-- `shared` is the api's own emit's unless given
local function play(ref: any, rows: { [string]: any }, clone: any?, shared: any?): lifetime.emit
  local emit = lifetime.emit(nil)
  local fx = lifetime.effect(emit, 0, nil)

  lifetime.run(fx, function(scope: lifetime.effect)
    local ctx = { ref = ref, obj = ref, scope = scope, shared = shared or plainShared() }
    local attrs = table.clone(rows)

    attrs.EmitCount = attrs.EmitCount or 10
    attrs.EmitDelay = attrs.EmitDelay or 0
    attrs.EmitDuration = attrs.EmitDuration or 0

    particle.play(ctx :: any, attrs, { TimeScale = still(ref.TimeScale) }, function()
      return clone or ref
    end)
  end)

  lifetime.seal(emit)

  return emit
end

harness.suite(function()
  -- owner, 2026-11-29: "switch particles off only if the plugin emits them
  -- through the emit button ... figure out the best solution". the tag is
  -- the intent an emit reads
  harness.describe("an emit of a particle emitter switched on", function()
    test("tagged, it takes the burst over its own emission and stays on, through the burst's end", function()
      local obj = emitter(true, true)
      local emit = play(obj, {})

      expect(obj.emitted).toEqual({ 10 })
      expect(obj.Enabled).toBe(true)

      scheduler.frame(0.5)
      scheduler.frame(0.5)

      expect(emit.done).toBe(true)
      expect(obj.Enabled).toBe(true)
    end)

    -- a game cancels a charge-up when its player is hit: the burst goes at
    -- once, and the emitter, left on, fills again at its Rate
    test("tagged, a clear of its emit wipes the air as before and leaves it on", function()
      local obj = emitter(true, true)
      local emit = play(obj, {})

      lifetime.clear(emit)

      expect(obj.cleared).toBe(1)
      expect(obj.Enabled).toBe(true)
    end)

    -- Roblox switches every new emitter on, and a game emitting one expects a
    -- burst alone
    test("untagged, it is switched off for its burst, as before", function()
      local obj = emitter(true, false)
      local emit = play(obj, {})

      expect(obj.emitted).toEqual({ 10 })
      expect(obj.Enabled).toBe(false)

      scheduler.frame(0.5)
      scheduler.frame(0.5)

      expect(emit.done).toBe(true)
      expect(obj.Enabled).toBe(false)
    end)

    test("tagged with an EmitDuration, it runs the window and is left off at its end, as before", function()
      local obj = emitter(true, true)
      local emit = play(obj, { EmitDuration = 0.3 })

      expect(obj.Enabled).toBe(true)

      scheduler.frame(0.4)
      scheduler.frame(0.4)

      expect(emit.done).toBe(true)
      expect(obj.Enabled).toBe(false)
    end)

    test("tagged but switched off, it is played over by nothing, bursts and stays off", function()
      local obj = emitter(false, true)

      expect(enabled_effects.emitsOver(obj, 0, true)).toBe(false)

      play(obj, {})

      expect(obj.emitted).toEqual({ 10 })
      expect(obj.Enabled).toBe(false)
    end)

    -- a window holding the emitter on is no emission of its own: the emit
    -- leaves the emitter to the window, which switches it off as it closes
    test("tagged, while another emit's window holds it on, an emit is not played over it", function()
      local obj = emitter(true, true)
      local window = play(obj, { EmitDuration = 0.3 })

      expect(obj.Enabled).toBe(true)
      expect(enabled_effects.emitsOver(obj, 0, true)).toBe(false)

      play(obj, {})

      scheduler.frame(0.4)
      scheduler.frame(0.4)

      expect(window.done).toBe(true)
      expect(obj.Enabled).toBe(false)
    end)

    -- a template outside the workspace plays on a clone, which is never left
    -- emitting by itself
    test("tagged, played on a clone, the clone bursts alone and the template is switched off, as before", function()
      local template = emitter(true, true)
      local clone = emitter(true, true)

      play(template, {}, clone)

      expect(clone.emitted).toEqual({ 10 })
      expect(clone.Enabled).toBe(false)
      expect(template.Enabled).toBe(false)
    end)
  end)

  -- a mesh, bezier, beam or other host copies its template, tag included, and
  -- emits the copy's children with an emit of its own. that emit plays what
  -- the host copied as it always has, so the copy's emitter is switched off
  harness.describe("a host's copy holding a tagged emitter switched on", function()
    -- what effects hands the dispatcher for `run`, with nothing dispatched
    local function sharedOf(run: () -> ()): { any }
      local seen = {}
      local dispatch = emitters.dispatch

      emitters.dispatch = function(_obj: any, _fx: any, shared: any)
        table.insert(seen, shared)
      end

      local ok, err = pcall(run)

      emitters.dispatch = dispatch

      if not ok then
        error(err, 0)
      end

      return seen
    end

    test("is switched off by the host's nested emit, and played over by the api's own", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()
      effects.init({ setup = true } :: any)
      registry.register(require("@vfx/particle"))

      local copy = harness.make("Part")
      local child = harness.make("ParticleEmitter", copy)

      child:AddTag(utility.ENABLED_VFX_TAG)

      local nested = sharedOf(function()
        effects.emitNested(copy, 1, nil, nil)
      end)
      local plain = sharedOf(function()
        effects.emit(0, child)
      end)

      registry.clear()

      expect(#nested).toBe(1)
      expect(nested[1].plain).toBe(false)
      expect(#plain).toBe(1)
      expect(plain[1].plain).toBe(true)

      -- the copy's emitter played under the nested emit's shared maps
      local obj = emitter(true, true)

      play(obj, {}, nil, nested[1])

      expect(obj.emitted).toEqual({ 10 })
      expect(obj.Enabled).toBe(false)
    end)
  end)
end)
