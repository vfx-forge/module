local clock = require("@mod/clock")
local harness = require("@tests/harness")
local lifetime = require("@mod/lifetime")
local scheduler = require("@mod/scheduler")
local test, expect = harness.test, harness.expect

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
end)
