const harness = require("@tests/harness")
const scheduler = require("@mod/scheduler")
const player = require("@mod/sequence/player")
const event_code = require("@mod/sequence/event_code")

const describe, test, expect = harness.describe, harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

const HOST = {
  setup = true,
  emit = function() end,
  enable = function() end,
  disable = function() end,
}

const function row(parent: Instance?, class: string, name: string, attrs: { [string]: any }): Instance
  const inst = harness.make(class, parent)

  inst.Name = name

  for field, value in attrs do
    inst:SetAttribute(field, value)
  end

  return inst
end

-- a sequence of one event, Hit at frame 2, whose code is `tabs`
const function sequenceOf(tabs: { event_code.Tab }): player.Sequence
  const root = row(nil, "Folder", "Root", {})
  const sequence = row(root, "Folder", "Seq", { version = 1, fps = 60, length = 30, runtime = "3.3.0" })
  const world = row(sequence, "Folder", "World", { kind = "world", order = 1 })

  row(world, "Folder", "Hit", { kind = "event", order = 1, frame = 2, key = "e1" })
  row(sequence, "ModuleScript", "Events", {})

  const load = event_code.load

  event_code.load = function()
    return { e1 = tabs }, nil
  end

  const made = player.new(root, HOST)

  event_code.load = load

  return made
end

const function tab(name: string, run: () -> ()): event_code.Tab
  return { name = name, line = 1, run = run }
end

const function frames(count: number)
  scheduler.start()

  for _ = 1, count do
    harness.render(1 / 60)
  end

  scheduler.stop()
end

-- a play whose Hit handler or first tab ends it with `method`
const function ended(method: "Stop" | "Clear", by: "handler" | "tab"): { string }
  const ran = {}

  local handle: player.Handle

  const sequence = sequenceOf({
    tab("First", function()
      table.insert(ran, "First")

      if by == "tab" then
        handle[method](handle)
      end
    end),
    tab("Second", function()
      table.insert(ran, "Second")
    end),
  })

  handle = sequence:Play({ origin = CFrame.new() })
  handle:GetEventSignal("Hit"):Connect(function()
    table.insert(ran, "signal")

    if by == "handler" then
      handle[method](handle)
    end
  end)

  frames(10)

  expect(handle:IsPlaying()).toBe(false)

  return ran
end

harness.suite(function()
  describe("a sequence's event code", function()
    test("runs after the event's signal, each tab on a thread of its own", function()
      const ran = {}
      const sequence = sequenceOf({
        tab("Waits", function()
          table.insert(ran, "Waits")
          task.wait(5)
          table.insert(ran, "never")
        end),
        tab("Next", function()
          table.insert(ran, "Next")
        end),
      })

      const handle = sequence:Play({ origin = CFrame.new() })

      handle:GetEventSignal("Hit"):Connect(function()
        table.insert(ran, "signal")
      end)

      frames(10)
      handle:Clear()

      expect(ran).toEqual({ "signal", "Waits", "Next" })
    end)

    test("a handler that clears the play at its event runs none of the event's code", function()
      expect(ended("Clear", "handler")).toEqual({ "signal" })
    end)

    test("a tab that clears its own play holds back the tabs after it", function()
      expect(ended("Clear", "tab")).toEqual({ "signal", "First" })
    end)

    test("a handler that stops the play at its event runs none of the event's code", function()
      expect(ended("Stop", "handler")).toEqual({ "signal" })
    end)

    test("a tab that stops its own play holds back the tabs after it", function()
      expect(ended("Stop", "tab")).toEqual({ "signal", "First" })
    end)

    test("an error reads a line of the tab only when it names the events module itself", function()
      const run = function() end
      const source = debug.info(run, "s")
      const code = { name = "Main", line = 10, run = run }

      expect(event_code.warning(code, "Hit", `{source}:12: boom`)).toBe('Event "Hit" (Main) line 3: boom')

      for _, other in { `{source}.Helper:12: boom`, `{source}2:12: boom` } do
        expect(event_code.warning(code, "Hit", other)).toBe(`Event "Hit" (Main): {other}`)
      end
    end)
  end)
end)
