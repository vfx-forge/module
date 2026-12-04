local attr = require("@mod/attributes")
local clock = require("@mod/clock")
local harness = require("@tests/harness")
local effects = require("@srv/effects")
local utility = require("@mod/utility")
local emitters = require("@root/emitters")
local lifetime = require("@mod/lifetime")
local registry = require("@mod/registry")
local scheduler = require("@mod/scheduler")
local enabled_effects = require("@srv/enabled_effects")
local test, expect = harness.test, harness.expect

local debris = require("@root/play/shockwave_debris")

local function effectUnder(reel: scheduler.Reel)
  return lifetime.effect(lifetime.emit(nil, reel.clock), 0, nil)
end

harness.suite(function()
  harness.describe("a reel of the scheduler", function()
    test("a step on a reel clock runs only in the reel's frame", function()
      local reel = scheduler.reel()
      local count = 0

      scheduler.add("compute", function()
        count += 1
      end, 0, nil, false, reel.clock)

      scheduler.frame(0.1)

      expect(count).toBe(0)

      reel.frame(0.1)
      reel.destroy()

      expect(count).toBe(1)
    end)

    test("a step owned by an effect under a reel runs in the reel", function()
      local reel = scheduler.reel()
      local fx = effectUnder(reel)
      local count = 0

      lifetime.step(fx, function()
        count += 1
      end)

      scheduler.frame(0.1)
      reel.frame(0.1)
      reel.destroy()

      expect(count).toBe(1)
    end)

    test("an adopted step moves into its owner's reel", function()
      local reel = scheduler.reel()
      local fx = effectUnder(reel)
      local where = "global"
      local log = {}

      local handle = scheduler.add("compute", function()
        table.insert(log, where)
      end)

      scheduler.adopt(handle, fx)

      scheduler.frame(0.1)
      where = "reel"
      reel.frame(0.1)
      where = "global"
      scheduler.frame(0.1)
      reel.destroy()

      expect(log).toEqual({ "reel" })
      expect(handle.Connected).toBe(false)
    end)

    test("a wait on a reel effect resumes after the reel's frames add up", function()
      local reel = scheduler.reel()
      local fx = effectUnder(reel)
      local resumed = false

      task.spawn(function()
        lifetime.wait(fx, 0.25)
        resumed = true
      end)

      for _ = 1, 5 do
        scheduler.frame(0.1)
      end

      expect(resumed).toBe(false)

      reel.frame(0.1)
      reel.frame(0.1)

      expect(resumed).toBe(false)

      reel.frame(0.1)
      reel.destroy()

      expect(resumed).toBe(true)
    end)

    test("a speed change reaches a child clock on the next reel frame", function()
      local reel = scheduler.reel()
      local parent = clock.new(reel.clock)
      local child = clock.new(parent)
      local seen = {}
      local changed = false

      -- the child steps first, so it reads its factor before the change
      scheduler.add("compute", function(deltaTime: number)
        table.insert(seen, deltaTime)
      end, 0, nil, false, child)

      scheduler.add("compute", function()
        if changed then
          return
        end

        changed = true
        clock.setSpeed(parent, 2)
        clock.refresh(parent)
      end, 0, nil, false, parent)

      reel.frame(0.1)
      reel.frame(0.1)
      reel.destroy()
      clock.drop(parent)

      expect(seen).toEqual({ 0.1, 0.2 })
    end)

    test("destroy disconnects every step of the reel", function()
      local reel = scheduler.reel()
      local fx = effectUnder(reel)
      local count = 0

      local stepped = lifetime.step(fx, function()
        count += 1
      end)

      local timed = scheduler.add("wait", function()
        count += 1
      end, 2, nil, false, reel.clock)

      reel.destroy()
      reel.frame(0.1)

      local late = scheduler.add("compute", function()
        count += 1
      end, 0, nil, false, reel.clock)

      reel.frame(0.1)

      expect(count).toBe(0)
      expect(stepped.Connected).toBe(false)
      expect(timed.Connected).toBe(false)
      expect(late.Connected).toBe(false)
    end)

    test("destroying a reel clears every emit made under it", function()
      local reel = scheduler.reel()
      local fx = effectUnder(reel)
      local done = effectUnder(reel)
      local released = false

      lifetime.hold(fx, function()
        released = true
      end)

      lifetime.clear(done.emit)
      reel.destroy()

      expect(fx.emit.cleared).toBe(true)
      expect(released).toBe(true)
    end)

    test("a reel frame inside a pass is refused", function()
      local reel = scheduler.reel()
      local ran = false
      local refused = false
      local handle: scheduler.Handle

      scheduler.add("compute", function()
        ran = true
      end, 0, nil, false, reel.clock)

      handle = scheduler.add("compute", function()
        handle:Disconnect()
        refused = not pcall(reel.frame, 0.1)
      end)

      scheduler.frame(0.1)
      reel.destroy()

      expect(refused).toBe(true)
      expect(ran).toBe(false)
    end)

    test("the reel's now counts only its frames", function()
      local reel = scheduler.reel()

      reel.frame(0.1)
      scheduler.frame(0.5)
      reel.frame(0.1)
      reel.frame(0.1)
      reel.destroy()

      expect(math.abs(reel.now - 0.3) < 1e-9).toBe(true)
    end)
  end)

  harness.describe("what plays under a reel", function()
    test("an enabled loop under a reel ticks only on reel frames", function()
      local tags = game:GetService("CollectionService")
      local getTagged = tags.GetTagged
      local placed, moved, dispatch = enabled_effects.placed, enabled_effects.moved, emitters.dispatch
      local scope = {}
      local ticks = 0

      tags.GetTagged = function()
        return {}
      end

      enabled_effects.placed = function()
        return true
      end

      enabled_effects.moved = function()
        return {} :: any
      end

      emitters.dispatch = function(_obj: any, _fx: any, _shared: any, _effect: any, constant: boolean?)
        if constant then
          ticks += 1
        end
      end

      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()
      registry.register({
        id = "ticks",
        display = { name = "ticks", order = 10 },
        classifier = "Model",
        constant = true,
        attributes = {},
        properties = {},
        emit = function() end,
      })
      effects.init({ setup = true } :: any)
      enabled_effects.init(scope, effects)

      local reel = scheduler.reel()
      local model = harness.make("Model")

      -- past the interval every frame, so every frame ticks
      model:SetAttribute("Rate", 20)
      attr.cache(model)

      local ok, err = pcall(function()
        enabled_effects.switch(model, true, { reel = reel, seed = 3 })

        for _ = 1, 6 do
          scheduler.frame(0.1)
        end

        expect(ticks).toBe(0)

        for _ = 1, 6 do
          reel.frame(0.1)
        end

        expect(ticks).toBe(6)
      end)

      enabled_effects.switch(model, false)
      enabled_effects.clear()
      reel.destroy()
      utility.cleanupScope(scope)

      tags.GetTagged = getTagged
      enabled_effects.placed, enabled_effects.moved, emitters.dispatch = placed, moved, dispatch

      if not ok then
        error(err, 0)
      end
    end)

    test("debris under a reel steps physics only in reel frames", function()
      local stepPhysics = debris.stepPhysics
      local plugin = utility.PLUGIN_CONTEXT
      local stepped = {}

      utility.PLUGIN_CONTEXT = true

      debris.stepPhysics = function(deltaTime: number, parts: { BasePart })
        table.insert(stepped, #parts)
      end

      local reel = scheduler.reel()
      local part = harness.make("Part", harness.make("Model"))

      local ok, err = pcall(function()
        table.insert(debris.physicsOf(reel), part :: any)

        scheduler.frame(0.1)

        expect(stepped).toEqual({})

        reel.frame(0.1)
        reel.frame(0.1)

        expect(stepped).toEqual({ 1, 1 })
      end)

      reel.destroy()
      utility.PLUGIN_CONTEXT = plugin
      debris.stepPhysics = stepPhysics

      if not ok then
        error(err, 0)
      end
    end)
  end)
end)
