local harness = require("@tests/harness")
local utility = require("@mod/utility")
local lifetime = require("@mod/lifetime")
local scheduler = require("@mod/scheduler")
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

-- an emit of `ref`, played on what `place` answers: the emitter itself, as one
-- in the workspace plays, unless a clone is given, as a template's does
local function play(ref: any, rows: { [string]: any }, clone: any?): lifetime.emit
  local emit = lifetime.emit(nil)
  local fx = lifetime.effect(emit, 0, nil)

  lifetime.run(fx, function(scope: lifetime.effect)
    local ctx = { ref = ref, obj = ref, scope = scope, shared = { unc = {}, ref = {}, held = {} } }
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

    test("tagged, a clear of its emit leaves what its own emission put in the air", function()
      local obj = emitter(true, true)
      local emit = play(obj, {})

      lifetime.clear(emit)

      expect(obj.cleared).toBe(0)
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

    test("tagged but switched off, it emits its burst and stays off", function()
      local obj = emitter(false, true)

      play(obj, {})

      expect(obj.emitted).toEqual({ 10 })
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
end)
