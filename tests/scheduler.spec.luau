local clock = require("@mod/clock")
local harness = require("@tests/harness")
local lifetime = require("@mod/lifetime")
local scheduler = require("@mod/scheduler")
local test, expect = harness.test, harness.expect

local function logging(log: { string }, name: string)
  return function()
    table.insert(log, name)
  end
end

local function disconnectAll(handles: { scheduler.Handle })
  for _, handle in handles do
    handle:Disconnect()
  end
end

harness.suite(function()
  harness.describe("a frame of the scheduler", function()
    test("runs the early phases, then the late ones, each late slot by depth", function()
      local log = {}
      local handles = {
        scheduler.add("follow", logging(log, "follow 2"), 2),
        scheduler.add("screen", logging(log, "screen 1"), 1),
        scheduler.add("follow", logging(log, "follow 0"), 0),
        scheduler.add("compute", logging(log, "compute")),
        scheduler.add("shake", logging(log, "shake")),
        scheduler.add("wait", logging(log, "wait")),
        scheduler.add("screen", logging(log, "screen 0"), 0),
        scheduler.add("undo", logging(log, "undo")),
      }

      scheduler.frame(0.1)
      disconnectAll(handles)

      expect(log).toEqual({ "undo", "wait", "compute", "shake", "screen 0", "screen 1", "follow 0", "follow 2" })
    end)

    test("hands every step the frame's delta", function()
      local seen = {}
      local handle = scheduler.add("compute", function(deltaTime: number)
        table.insert(seen, deltaTime)
      end)

      scheduler.frame(0.25)
      scheduler.frame(0.5)
      handle:Disconnect()

      expect(seen).toEqual({ 0.25, 0.5 })
    end)

    test("keeps the order steps were added in after one of them leaves", function()
      local log = {}
      local a = scheduler.add("compute", logging(log, "a"))
      local b = scheduler.add("compute", logging(log, "b"))
      local c = scheduler.add("compute", logging(log, "c"))
      local d = scheduler.add("compute", logging(log, "d"))

      b:Disconnect()
      scheduler.frame(0.1)
      scheduler.frame(0.1)
      disconnectAll({ a, c, d })

      expect(log).toEqual({ "a", "c", "d", "a", "c", "d" })
    end)

    test("a step disconnected by an earlier one in the same pass does not run", function()
      local log = {}
      local later: scheduler.Handle
      local first = scheduler.add("compute", function()
        table.insert(log, "first")
        later:Disconnect()
      end)

      later = scheduler.add("compute", logging(log, "later"))

      scheduler.frame(0.1)
      scheduler.frame(0.1)
      first:Disconnect()

      expect(log).toEqual({ "first", "first" })
    end)

    -- a timer that ends and wakes a body starting new tweens is the shape
    -- this pins: the new ones step from the next frame, and a follower the
    -- body starts early in the frame follows in that same frame
    test("a step added during a pass waits for its bucket's next pass", function()
      local log = {}
      local added = {}
      local spawner: scheduler.Handle

      spawner = scheduler.add("compute", function()
        spawner:Disconnect()

        table.insert(added, scheduler.add("compute", logging(log, "computed")))
        table.insert(added, scheduler.add("follow", logging(log, "followed"), 0))
      end)

      scheduler.frame(0.1)
      table.insert(log, "|")
      scheduler.frame(0.1)
      disconnectAll(added)

      expect(log).toEqual({ "followed", "|", "computed", "followed" })
    end)

    test("a step that throws is dropped and reported once, and its bucket carries on", function()
      local log = {}
      local told = {}
      local owner = {}
      local previous = scheduler.failed

      scheduler.failed = function(o: any)
        table.insert(told, o)
      end

      local before = scheduler.add("compute", logging(log, "before"))
      local thrower = scheduler.add("compute", function()
        table.insert(log, "thrower")
        error("boom")
      end, 0, owner)
      local after = scheduler.add("compute", logging(log, "after"))

      local warnings = harness.captureWarnings(function()
        scheduler.frame(0.1)
        scheduler.frame(0.1)
      end)

      scheduler.failed = previous
      disconnectAll({ before, after })

      expect(log).toEqual({ "before", "thrower", "after", "before", "after" })
      expect(#warnings).toBe(1)
      expect(thrower.Connected).toBe(false)
      expect(#told).toBe(1)
      expect(told[1]).toBe(owner)
      expect(string.find(warnings[1], "function sweep", 1, true) ~= nil).toBe(true)
    end)

    test("a throwing step with no owner is dropped, tells no one, and warns once", function()
      local log = {}
      local runs = 0
      local told = 0
      local previous = scheduler.failed

      scheduler.failed = function()
        told += 1
      end

      local before = scheduler.add("compute", logging(log, "before"))
      local thrower = scheduler.add("compute", function()
        runs += 1
        error("boom")
      end)
      local after = scheduler.add("compute", logging(log, "after"))

      local warnings = harness.captureWarnings(function()
        scheduler.frame(0.1)
        scheduler.frame(0.1)
      end)

      scheduler.failed = previous
      disconnectAll({ before, after })

      expect(runs).toBe(1)
      expect(told).toBe(0)
      expect(thrower.Connected).toBe(false)
      expect(#warnings).toBe(1)
      expect(log).toEqual({ "before", "after", "before", "after" })
      expect(string.find(warnings[1], "function sweep", 1, true) ~= nil).toBe(true)
    end)

    test("a step added to survive a throw warns once and keeps running", function()
      local log = {}
      local runs = 0
      local told = 0
      local previous = scheduler.failed

      scheduler.failed = function()
        told += 1
      end

      local thrower = scheduler.add("compute", function()
        runs += 1
        error("boom")
      end, 0, nil, true)
      local after = scheduler.add("compute", logging(log, "after"))

      local warnings = harness.captureWarnings(function()
        scheduler.frame(0.1)
        scheduler.frame(0.1)
        scheduler.frame(0.1)
      end)

      local connected = thrower.Connected

      scheduler.failed = previous
      disconnectAll({ thrower, after })

      expect(runs).toBe(3)
      expect(told).toBe(0)
      expect(connected).toBe(true)
      expect(#warnings).toBe(1)
      expect(log).toEqual({ "after", "after", "after" })
    end)

    test("an owner whose release throws is logged once, and the pass carries on", function()
      local log = {}
      local previous = scheduler.failed

      scheduler.failed = function()
        error("release")
      end

      local thrower = scheduler.add("compute", function()
        error("boom")
      end, 0, {})
      local after = scheduler.add("compute", logging(log, "after"))

      local warnings = harness.captureWarnings(function()
        scheduler.frame(0.1)
        scheduler.frame(0.1)
      end)

      scheduler.failed = previous
      after:Disconnect()

      expect(log).toEqual({ "after", "after" })
      expect(#warnings).toBe(2)
      expect(string.find(warnings[2], "release", 1, true) ~= nil).toBe(true)
      expect(thrower.Connected).toBe(false)
    end)

    test("a frame started inside a pass is skipped with a warning, and the pass carries on", function()
      local log = {}
      local reentered = 0
      local reentrant = scheduler.add("compute", function()
        reentered += 1
        scheduler.compute(0.1)
      end)
      local after = scheduler.add("compute", logging(log, "after"))

      local warnings = harness.captureWarnings(function()
        scheduler.frame(0.1)
      end)

      disconnectAll({ reentrant, after })

      expect(reentered).toBe(1)
      expect(log).toEqual({ "after" })
      expect(#warnings).toBe(1)
    end)

    test("a shallower depth added during a deeper one's pass runs from the next frame, in depth order", function()
      local log = {}
      local added: scheduler.Handle? = nil
      local deep = scheduler.add("follow", function()
        table.insert(log, "deep")

        if added == nil then
          added = scheduler.add("follow", logging(log, "shallow"), 1)
        end
      end, 3)

      scheduler.frame(0.1)
      table.insert(log, "|")
      scheduler.frame(0.1)
      deep:Disconnect()

      if added then
        added:Disconnect()
      end

      expect(log).toEqual({ "deep", "|", "shallow", "deep" })
    end)
  end)

  harness.describe("a step's first frame", function()
    test("a step added after a stall counts only the time since, and one already running the whole frame", function()
      harness.realTime(function(at: (seconds: number) -> ())
        const running, added = {}, {}
        const before = scheduler.add("compute", function(deltaTime: number)
          table.insert(running, deltaTime)
        end)

        scheduler.frame(0.015625)

        -- a script holds the frame up for 1.25 s, then emits
        at(1.25)

        const after = scheduler.add("compute", function(deltaTime: number)
          table.insert(added, deltaTime)
        end)

        at(1.265625)
        scheduler.frame(1.265625)
        at(1.28125)
        scheduler.frame(0.015625)
        disconnectAll({ before, after })

        expect(running).toEqual({ 0.015625, 1.265625, 0.015625 })
        expect(added).toEqual({ 0.015625, 0.015625 })
      end)
    end)

    test("a wait started after a stall runs its whole length after it", function()
      harness.realTime(function(at: (seconds: number) -> ())
        const log = {}
        const fx = lifetime.effect(lifetime.emit(nil), 0, nil)

        scheduler.frame(0.25)
        at(1.5)

        lifetime.run(fx, function(scope: lifetime.effect)
          table.insert(log, lifetime.wait(scope, 0.5))
        end)

        at(1.75)
        scheduler.frame(1.75)

        expect(#log).toBe(0)

        at(2)
        scheduler.frame(0.25)

        expect(log).toEqual({ 0.5 })
      end)
    end)

    test("on a slowed clock, and beside a reel, the time since the add is what is scaled", function()
      harness.realTime(function(at: (seconds: number) -> ())
        const emit = lifetime.emit(nil)
        const fx = lifetime.effect(emit, 0, nil)
        const reel = scheduler.reel()
        const seen = {}

        clock.setSpeed(fx.clock, 0.5)
        scheduler.frame(0.25)
        at(1)

        lifetime.step(fx, function(deltaTime: number)
          table.insert(seen, deltaTime)
        end)

        at(1.25)
        scheduler.frame(1.25)
        at(1.5)
        scheduler.frame(0.25)
        lifetime.clear(emit)
        reel.destroy()

        expect(seen).toEqual({ 0.125, 0.125 })
      end)
    end)

    test("a step added in a pass, one kept for the session and one in a reel get the whole delta", function()
      harness.realTime(function(at: (seconds: number) -> ())
        const reel = scheduler.reel()
        const seen = {}
        const handles = {}

        const function into(name: string)
          return function(deltaTime: number)
            table.insert(seen, `{name} {deltaTime}`)
          end
        end

        local open = false

        table.insert(
          handles,
          scheduler.add("compute", function()
            if open then
              open = false
              table.insert(handles, scheduler.add("compute", into("nested"), 1))
            end
          end)
        )

        scheduler.frame(0.25)
        at(1)

        open = true
        table.insert(handles, scheduler.add("compute", into("kept"), 0, nil, true))
        table.insert(handles, scheduler.add("compute", into("reeled"), 0, nil, false, reel.clock))

        at(1.25)
        scheduler.frame(1.25)
        reel.frame(0.5)
        disconnectAll(handles)
        reel.destroy()

        expect(seen).toEqual({ "kept 1.25", "nested 1.25", "reeled 0.5" })
      end)
    end)

    test("a step added between a frame's halves runs none of it, then the next frame less its lag", function()
      harness.realTime(function(at: (seconds: number) -> ())
        const seen = {}

        scheduler.compute(0.25)
        at(0.125)

        const handle = scheduler.add("follow", function(deltaTime: number)
          table.insert(seen, deltaTime)
        end)

        scheduler.late(0.25)
        at(0.25)
        scheduler.frame(0.25)
        at(0.5)
        scheduler.frame(0.25)
        handle:Disconnect()

        expect(seen).toEqual({ 0, 0.125, 0.25 })
      end)
    end)

    test("a pin is put back when what ran under it throws", function()
      const stamp = { born = 0, lag = 0, at = 0 }
      local inside = false

      const ok = pcall(scheduler.pinning, stamp, function()
        inside = scheduler.stamp() == stamp
        error("thrown under the pin", 0)
      end)

      expect(inside).toBe(true)
      expect(ok).toBe(false)
      expect(scheduler.stamp() == stamp).toBe(false)
    end)

    test("pins that end out of order across a yield leave none standing, and a frame drops one left open", function()
      const first = { born = 0, lag = 0, at = 0 }
      const second = { born = 0, lag = 0, at = 0 }
      const third = { born = 0, lag = 0, at = 0 }

      const function held(stamp: scheduler.Stamp)
        return coroutine.create(function()
          scheduler.pinning(stamp, function()
            coroutine.yield()
          end)
        end)
      end

      const function standing()
        const stamp = scheduler.stamp()

        return if stamp == first
          then "first"
          elseif stamp == second then "second"
          elseif stamp == third then "third"
          else nil
      end

      const a = held(first)
      const c = held(third)
      local inside = nil

      coroutine.resume(a)
      scheduler.pinning(second, function()
        inside = standing()
      end)

      expect(inside).toBe("second")
      expect(standing()).toBe("first")

      coroutine.resume(c)
      coroutine.resume(a)

      expect(standing()).toBe("third")

      coroutine.resume(c)

      expect(standing()).toBe(nil)

      const d = held(first)

      coroutine.resume(d)
      scheduler.frame(0)

      expect(standing()).toBe(nil)

      coroutine.resume(d)

      expect(standing()).toBe(nil)
    end)

    test("a stopped scheduler stepped by hand hands a step the whole delta however long it stood", function()
      harness.realTime(function(at: (seconds: number) -> ())
        const seen = {}

        scheduler.stop()
        scheduler.frame(0.25)
        at(5)

        const handle = scheduler.add("compute", function(deltaTime: number)
          table.insert(seen, deltaTime)
        end)

        at(5.25)
        scheduler.frame(0.25)
        handle:Disconnect()
        scheduler.start()

        expect(seen).toEqual({ 0.25 })
      end)
    end)
  end)

  harness.describe("a step an effect holds", function()
    test("one added with no owner moves onto the effect's clock from its next frame", function()
      local emit = lifetime.emit(nil)
      local fx = lifetime.effect(emit, 0, nil)
      local seen = 0

      clock.setSpeed(fx.clock, 0.5)

      local handle = scheduler.add("compute", function(deltaTime: number)
        seen += deltaTime
      end)

      scheduler.frame(1)
      expect(seen).toBe(1)

      lifetime.hold(fx, handle)

      seen = 0
      scheduler.frame(1)

      expect(seen).toBe(0.5)

      lifetime.clear(emit)

      expect(handle.Connected).toBe(false)

      scheduler.frame(0)
    end)

    test("one added on a clock of its own keeps it, and one kept for the session is never adopted", function()
      local emit = lifetime.emit(nil)
      local fx = lifetime.effect(emit, 0, nil)
      local own = clock.new(clock.global)
      local seen = { own = 0, kept = 0 }

      clock.setSpeed(fx.clock, 0.5)
      clock.setSpeed(own, 2)

      local timed = scheduler.add("compute", function(deltaTime: number)
        seen.own += deltaTime
      end, 0, nil, false, own)

      local kept = scheduler.add("compute", function(deltaTime: number)
        seen.kept += deltaTime
      end, 0, nil, true)

      lifetime.hold(fx, timed)
      scheduler.adopt(kept, fx)

      scheduler.frame(0)
      scheduler.frame(1)

      expect(seen.own).toBe(2)
      expect(seen.kept).toBe(1)

      kept:Disconnect()
      lifetime.clear(emit)
      clock.drop(own)
      scheduler.frame(0)
    end)
  end)

  harness.describe("the scheduler's bindings", function()
    test("a running game binds the early half at First and the late half after Last, under one suffix", function()
      local binds = {}
      local unbinds = {}
      local running = {
        IsRunning = function()
          return true
        end,
        BindToRenderStep = function(_, name: string, priority: number, fn: (deltaTime: number) -> ())
          table.insert(binds, { name = name, priority = priority, fn = fn })
        end,
        UnbindFromRenderStep = function(_, name: string)
          table.insert(unbinds, name)
        end,
      }

      scheduler.stop()
      scheduler.start(running)

      local log = {}
      local computed = scheduler.add("compute", logging(log, "computed"))
      local followed = scheduler.add("follow", logging(log, "followed"), 0)

      binds[1].fn(0.1)
      table.insert(log, "|")
      binds[2].fn(0.1)

      scheduler.stop()
      scheduler.start()
      disconnectAll({ computed, followed })

      local computeSuffix = string.match(binds[1].name, "^forge_compute_(%x+)$")
      local lateSuffix = string.match(binds[2].name, "^forge_late_(%x+)$")

      expect(#binds).toBe(2)
      expect(binds[1].priority).toBe(Enum.RenderPriority.First.Value)
      expect(binds[2].priority).toBe(Enum.RenderPriority.Last.Value + 1)
      expect(computeSuffix ~= nil and computeSuffix == lateSuffix).toBe(true)
      expect(log).toEqual({ "computed", "|", "followed" })
      expect(unbinds).toEqual({ binds[1].name, binds[2].name })
    end)

    test("the editor runs both halves in one connection, and a stopped scheduler binds nothing", function()
      local connections = {}
      local editor = {
        IsRunning = function()
          return false
        end,
        RenderStepped = {
          Connect = function(_, fn: (deltaTime: number) -> ())
            table.insert(connections, fn)

            return {
              Disconnect = function() end,
            }
          end,
        },
      }

      scheduler.stop()
      scheduler.start(editor)

      local log = {}
      local handles = {
        scheduler.add("follow", logging(log, "followed"), 0),
        scheduler.add("compute", logging(log, "computed")),
      }

      connections[1](0.1)
      scheduler.stop()
      table.insert(handles, scheduler.add("compute", logging(log, "late add")))
      scheduler.start()
      disconnectAll(handles)

      expect(#connections).toBe(1)
      expect(log).toEqual({ "computed", "followed" })
    end)
    test("a start while bound keeps the service it bound to, and stop unbinds from that one", function()
      local unbinds = {}

      local function service(name: string)
        return {
          IsRunning = function()
            return true
          end,
          BindToRenderStep = function() end,
          UnbindFromRenderStep = function()
            table.insert(unbinds, name)
          end,
        }
      end

      scheduler.stop()
      scheduler.start(service("first"))

      local handle = scheduler.add("compute", function() end)

      scheduler.start(service("second"))
      scheduler.stop()
      scheduler.start()
      handle:Disconnect()

      expect(unbinds).toEqual({ "first", "first" })
    end)
  end)
end)
