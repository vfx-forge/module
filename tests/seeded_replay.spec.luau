local knob = require("@mod/knob")
local mods = require("@mod/mods")
local shape = require("@mod/shape")
local harness = require("@tests/harness")
local effects = require("@srv/effects")
local lifetime = require("@mod/lifetime")
local registry = require("@mod/registry")
local scheduler = require("@mod/scheduler")
local test, expect = harness.test, harness.expect

local FRAME = 1 / 60

local function equal(a: any, b: any): boolean
  return (pcall(function()
    expect(a).toEqual(b)
  end))
end

type Record = { lives: { number }, ends: { Vector3 } }

-- a stand-in that plays like a mesh burst: per piece a lifetime drawn through
-- its ranged row, a spawn point on a box and a drift drawn every frame
local function pieces(log: { [string]: Record })
  return {
    id = "pieces",
    display = { name = "pieces", order = 10 },
    classifier = "Part",
    attributes = { Life = knob(NumberRange.new(1, 3)):mod() },
    properties = {},
    emit = function(ctx: any, attrs: any)
      local scope = ctx.scope
      local rng = lifetime.random(scope)
      local record: Record = { lives = {}, ends = {} }

      log[ctx.ref.Name] = record

      for i = 1, 3 do
        table.insert(record.lives, attrs.Life(nil, 1).at(0))

        local at = shape.box(CFrame.new(), Vector3.one * 4, { random = rng }).Position

        record.ends[i] = at

        lifetime.step(scope, function(deltaTime: number)
          at += Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(-1, 1), rng:NextNumber(-1, 1)) * deltaTime
          record.ends[i] = at
        end)
      end

      lifetime.wait(scope, 10)
    end,
  }
end

-- a stand-in on a model that emits the model's children nested under it
local function host()
  return {
    id = "host",
    display = { name = "host", order = 10 },
    classifier = "Model",
    components = "Instance",
    attributes = {},
    properties = {},
    emit = function(ctx: any)
      local scope = ctx.scope
      local children = lifetime.join(scope)

      scope.effects.emitNested(ctx.ref, scope.depth + 1, scope, children)
      lifetime.awaitJoin(children)
    end,
  }
end

local function fresh(...: any)
  registry.clear()
  registry.configure({ query = harness.query })
  harness.reset()
  effects.init({ setup = true } :: any)

  for _, module in { ... } do
    registry.register(module)
  end
end

-- one emit of `root` under a reel of its own, run 30 frames
local function run(root: Instance, options: { [string]: any })
  local reel = scheduler.reel()
  local given = table.clone(options)

  given.reel = reel

  local env = effects.emit(0, root, given)

  for _ = 1, 30 do
    reel.frame(FRAME)
  end

  env:Clear()
  reel.destroy()
end

local function modelOf(names: { string }): Model
  local model = harness.make("Model") :: Model

  for _, name in names do
    harness.make("Part", model).Name = name
  end

  return model
end

harness.suite(function()
  harness.describe("a seeded emit", function()
    test("the same seed draws the same", function()
      local log = {}
      fresh(pieces(log))

      local part = harness.make("Part")
      part.Name = "a"

      run(part, { seed = 7 })
      local first = log.a

      run(part, { seed = 7 })
      local again = log.a

      run(part, { seed = 8 })
      local other = log.a

      expect(again).toEqual(first)
      expect(equal(other.lives, first.lives)).toBe(false)
      expect(equal(other.ends, first.ends)).toBe(false)
    end)

    test("a sibling effect leaves the first one's draws as they were", function()
      local log = {}
      fresh(pieces(log))

      run(modelOf({ "a" }), { seed = 7 })
      local alone = log.a

      run(modelOf({ "a", "b" }), { seed = 7 })

      expect(log.a).toEqual(alone)
      expect(equal(log.b, alone)).toBe(false)
    end)

    test("a nested emit replays with its host", function()
      local log = {}
      fresh(pieces(log), host())

      local model = modelOf({ "nested" })

      run(model, { seed = 7 })
      local first = log.nested

      run(model, { seed = 7 })

      expect(first ~= nil).toBe(true)
      expect(log.nested).toEqual(first)
    end)

    test("mods.roll draws from the effect's generator", function()
      local queue = mods.draw(0, 1).start
      local a = lifetime.effect(lifetime.emit(nil, nil, 7), 0, nil)
      local b = lifetime.effect(lifetime.emit(nil, nil, 7), 0, nil)

      local first = mods.roll(queue, nil, lifetime.random(a))
      local second = mods.roll(queue, nil, lifetime.random(b))

      expect(second.draws).toEqual(first.draws)
      expect(second.envelope).toBe(first.envelope)
    end)

    test("a reel emit ignores the budget", function()
      local started = {}

      fresh({
        id = "notes",
        display = { name = "notes", order = 10 },
        classifier = "Folder",
        attributes = {},
        properties = {},
        emit = function(ctx: any)
          table.insert(started, ctx.ref.Name)
        end,
      })

      local folders = {}

      for _, name in { "a", "b", "c" } do
        local folder = harness.make("Folder")
        folder.Name = name
        table.insert(folders, folder)
      end

      local reel = scheduler.reel()
      local budget = effects.budget

      effects.budget = 1e-9

      local env = effects.emit(0, folders[1], folders[2], folders[3], { reel = reel })

      effects.budget = budget

      expect(started).toEqual({ "a", "b", "c" })

      env:Clear()
      reel.destroy()
    end)

    test("an unseeded emit still varies", function()
      local log = {}
      fresh(pieces(log))

      local part = harness.make("Part")
      part.Name = "a"

      run(part, {})
      local first = log.a

      run(part, {})

      expect(equal(log.a.lives, first.lives)).toBe(false)
    end)
  end)
end)
