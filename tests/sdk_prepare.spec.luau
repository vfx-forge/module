const harness = require("@tests/harness")
const effects = require("@srv/effects")
const registry = require("@mod/registry")
const scheduler = require("@mod/scheduler")
const test, expect = harness.test, harness.expect

const load = require("@root/sdk/load")
const custom = require("@root/sdk/custom")

type Calls = { emit: number, prepare: number, done: number, rows: { any } }

-- a custom effect counting what it is asked, its prepare waiting Ready seconds
const function effect(calls: Calls, extra: { [string]: any }?)
  const out: { [string]: any } = {
    sdk_version = 1,
    id = "my_effect",
    display = { name = "My Effect" },
    classifier = "Folder.MyEffect",
    params = function(sdk: any)
      return {
        attributes = {
          Ready = sdk.knob(0.5):min(0):unit("seconds"),
        },
      }
    end,
    emit = function()
      calls.emit += 1
    end,
    prepare = function(sdk: any, ctx: any, attrs: any)
      calls.prepare += 1
      table.insert(calls.rows, attrs.Ready)
      sdk.wait(ctx, attrs.Ready)
      calls.done += 1
    end,
  }

  for k, v in extra or {} do
    out[k] = v
  end

  return out
end

const function counted(): Calls
  return { emit = 0, prepare = 0, done = 0, rows = {} }
end

const function fresh()
  custom.clear()
  registry.clear()
  registry.configure({ query = harness.query })
  harness.reset()
  effects.init({ setup = true } :: any)
end

const function tagged(parent: Instance?): Instance
  const folder = harness.make("Folder", parent or harness.make("Folder"))

  folder:AddTag("MyEffect")

  return folder
end

harness.suite(function()
  harness.describe("preparing a custom effect", function()
    test("an effect with no prepare is left alone, and nothing is made for it", function()
      fresh()

      const calls = counted()

      expect(custom.add("a", effect(calls, { prepare = false }), "ReplicatedStorage.MyEffect")).toBe(false)

      const author = effect(calls)

      author.prepare = nil
      expect(custom.add("a", author, "ReplicatedStorage.MyEffect")).toBe(true)
      expect(registry.get("my_effect").prepare).toBe(nil)

      const env = effects.prepare(tagged())

      expect(env.Finished:getStatus()).toBe("Resolved")
      expect(env).toBe(effects.prepare(tagged()))
      expect(calls.emit).toBe(0)
    end)

    test("a prepare that is no function is refused by name", function()
      fresh()

      const _, found = load.assemble(effect(counted(), { prepare = 3 }), "ReplicatedStorage.MyEffect")

      expect(found).toEqual({ "prepare must be a function" })
    end)

    test("prepare is handed the rows, runs on its own thread and plays nothing", function()
      fresh()

      const calls = counted()

      custom.add("a", effect(calls), "ReplicatedStorage.MyEffect")

      const inst = tagged()

      inst:SetAttribute("Ready", 0.25)

      const env = effects.prepare(inst)

      -- back before the prepare is through its wait
      expect(calls.prepare).toBe(1)
      expect(calls.done).toBe(0)
      expect(calls.rows).toEqual({ 0.25 })
      expect(env.Finished:getStatus()).toBe("Started")

      scheduler.frame(0.125)
      expect(calls.done).toBe(0)

      scheduler.frame(0.25)
      expect(calls.done).toBe(1)
      expect(env.Finished:getStatus()).toBe("Resolved")
      expect(calls.emit).toBe(0)
    end)

    test("every effect under a container is prepared, and each call asks again", function()
      fresh()

      const calls = counted()

      custom.add("a", effect(calls), "ReplicatedStorage.MyEffect")

      const root = harness.make("Folder")

      tagged(root)
      tagged(harness.make("Folder", root))
      harness.make("Folder", root)

      effects.prepare(root)
      expect(calls.prepare).toBe(2)

      effects.prepare(root)
      expect(calls.prepare).toBe(4)
    end)

    test("a prepare that throws is contained, said once, and the emit still plays", function()
      fresh()

      const calls = counted()

      custom.add(
        "a",
        effect(calls, {
          prepare = function()
            calls.prepare += 1
            error("no ground here")
          end,
        }),
        "ReplicatedStorage.MyEffect"
      )

      const inst = tagged()

      local env: any

      const warnings = harness.captureWarnings(function()
        env = effects.prepare(inst)
        effects.prepare(inst)
      end)

      expect(calls.prepare).toBe(2)
      expect(#warnings).toBe(1)
      expect(string.find(warnings[1], "no ground here", 1, true) ~= nil).toBe(true)
      expect(env.Finished:getStatus()).toBe("Resolved")

      effects.emit(0, inst)
      expect(calls.emit).toBe(1)
    end)

    test("an emit's options table after the instances is taken and not read", function()
      fresh()

      const calls = counted()

      custom.add("a", effect(calls), "ReplicatedStorage.MyEffect")

      const inst = tagged()

      local env: any

      const warnings = harness.captureWarnings(function()
        env = effects.prepare(inst, { seed = 7, budget = 0 })
      end)

      expect(#warnings).toBe(0)
      expect(calls.prepare).toBe(1)
      expect(env.Finished:getStatus()).toBe("Started")

      env.Clear()
    end)

    test("an argument that is no instance is left out and said once", function()
      effects.deinit()
      fresh()

      const calls = counted()

      custom.add("a", effect(calls), "ReplicatedStorage.MyEffect")

      const inst = tagged()

      const warnings = harness.captureWarnings(function()
        effects.prepare("Slam" :: any, inst, 3 :: any)
        effects.prepare(nil :: any, inst)
      end)

      expect(calls.prepare).toBe(2)
      expect(#warnings).toBe(1)
      expect(string.find(warnings[1], "prepare takes instances", 1, true) ~= nil).toBe(true)
    end)

    test("Clear ends a prepare where it waits, letting go of what it held", function()
      fresh()

      const calls = counted()

      local released = 0

      custom.add(
        "a",
        effect(calls, {
          prepare = function(sdk: any, ctx: any)
            sdk.hold(ctx, function()
              released += 1
            end)
            sdk.wait(ctx, 1)
            calls.done += 1
          end,
        }),
        "ReplicatedStorage.MyEffect"
      )

      const env = effects.prepare(tagged())

      env.Clear()
      scheduler.frame(2)

      expect(released).toBe(1)
      expect(calls.done).toBe(0)
      expect(env.Finished:getStatus()).toBe("Resolved")
    end)
  end)
end)
