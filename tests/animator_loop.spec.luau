const harness = require("@tests/harness")
const mods = require("@mod/mods")
const codec = require("@mod/modifier_codec")
const frame = require("@mod/modifier_frame")
const value = require("@mod/value")
const utility = require("@mod/utility")
const effects = require("@srv/effects")
const emitters = require("@root/emitters")
const animator = require("@vfx/animator")
const lifetime = require("@mod/lifetime")
const registry = require("@mod/registry")
const timing_common = require("@mod/common/timing")
const test, expect = harness.test, harness.expect

const play = require("@root/play/animator") :: any

frame.configure(harness.fakeEncoding, harness.fakeCompression)

-- nothing here is the DataModel, so the harness answers what is still in the place
play.engine.alive = harness.alive

-- a value written to a property comes back single precision
const EPSILON = 1e-6

-- where the part rests, which no lane below names
const REST = 0.2

const function noop() end

const function near(a: number, b: number): boolean
  return math.abs(a - b) < EPSILON
end

-- an emit of a root, the way the effects service makes one: the root with its
-- own module, then every hit of the scan under it
const function emit(root: Instance)
  const em = lifetime.emit(nil)
  const shared = { unc = {}, ref = {}, held = {} }
  const claimant = registry.of(root)

  const function dispatch(obj: Instance, effect: registry.Module?)
    lifetime.run(lifetime.effect(em, 0, nil), function(scope)
      emitters.dispatch(obj, scope, shared, effect)
    end)
  end

  dispatch(root, claimant)

  for _, hit in registry.scan(root, claimant) do
    dispatch(hit.instance, hit.effect)
  end

  lifetime.seal(em)

  return em
end

-- the registry holding the animator and, for `hosted`, an effect on every
-- part that lasts that long
const function setup(hosted: number?)
  registry.clear()
  registry.configure({ query = harness.query })
  registry.register(animator :: any)

  if hosted ~= nil then
    registry.register({
      id = "loop_host",
      display = { name = "Host", order = 10 },
      classifier = "Part",
      attributes = {},
      properties = {},
      duration = function()
        return hosted
      end,
      emit = noop,
    } :: any)
  end

  harness.reset()
end

-- the effects service holding the animator and a piece: a model that plays
-- its children nested, lives `life` seconds of its own and then waits for
-- them, cutting their loops first when `cuts`
const function nesting(life: number, cuts: boolean)
  setup()
  effects.init({ setup = true } :: any)

  registry.register({
    id = "loop_piece",
    display = { name = "Piece", order = 10 },
    classifier = "Model",
    components = "Instance",
    attributes = {},
    properties = {},
    emit = function(ctx: any)
      const scope = ctx.scope
      const children = lifetime.join(scope)

      scope.effects.emitNested(ctx.ref, scope.depth + 1, scope, children)
      lifetime.wait(scope, life)

      if cuts then
        lifetime.cut(children)
      end

      lifetime.awaitJoin(children)
    end,
  } :: any)
end

-- a part resting at REST and an animator under it whose start lane takes its
-- Transparency from 0 to 1 over a second
const function ramp(loop: boolean?, count: number?, finish: { any }?): (any, Instance)
  const part = harness.make("Part") :: any
  const held = harness.make("RayValue", part)

  part.Transparency = REST
  held:AddTag(utility.PROPERTY_ANIMATOR_TAG)
  held:SetAttribute("Property", "Transparency")
  held:SetAttribute("Loop", loop)
  held:SetAttribute("LoopCount", count)

  held:SetAttribute(
    mods.attrName("property", "Transparency"),
    frame.frame(codec.encode({
      lanes = {
        start = { { kind = "tween", chain = false, duration = 1, start = value.lit(0), finish = value.lit(1) } },
        ["end"] = finish,
      },
    }))
  )

  return part, held
end

-- the part's Transparency a quarter second apart, from the first frame after
-- the emit
const function sampled(part: any, frames: number): { number }
  const out = table.create(frames)

  for i = 1, frames do
    harness.render(0.25)
    out[i] = part.Transparency
  end

  return out
end

const function expectValues(got: { number }, want: { number })
  for i, v in want do
    expect(`{i}: {near(got[i], v)} {got[i]}`).toBe(`{i}: true {got[i]}`)
  end
end

harness.suite(function()
  harness.describe("a looped lane's cycles", function()
    test("a count is that many, whatever the room", function()
      expect(timing_common.repeats(1, 3)).toBe(3)
      expect(timing_common.repeats(1, 3, 1.5)).toBe(3)
      expect(timing_common.repeats(1, 3.9)).toBe(3)
    end)

    test("a count of 0 is the whole cycles that fit, and one where nothing says", function()
      expect(timing_common.repeats(1, 0, 2.5)).toBe(2)
      expect(timing_common.repeats(0.1, 0, 0.3)).toBe(3)
      expect(timing_common.repeats(1, 0, 0.5)).toBe(1)
      expect(timing_common.repeats(1, 0)).toBe(1)
      expect(timing_common.repeats(1, nil)).toBe(1)
    end)

    test("a capped count is held to what fits", function()
      expect(timing_common.repeats(1, 5, 3, true)).toBe(3)
      expect(timing_common.repeats(1, 2, 3, true)).toBe(2)
      expect(timing_common.repeats(1, 5, 0.5, true)).toBe(1)
    end)

    test("a cycle of no length, or a count that is no number, plays once", function()
      expect(timing_common.repeats(0, 3)).toBe(1)
      expect(timing_common.repeats(1, math.huge)).toBe(1)
      expect(timing_common.repeats(1, 0 / 0)).toBe(1)
    end)
  end)

  harness.describe("a Property Animator's loop", function()
    test("one that does not loop plays once and gives the property back, whatever count it stores", function()
      setup()

      const part, held = ramp(false, 3)

      emit(held)

      expectValues(sampled(part, 6), { 0.25, 0.5, 0.75, 1, REST, REST })
    end)

    test("a counted loop starts its lane again every cycle, holds its end and gives the property back", function()
      setup()

      const part, held = ramp(true, 3)

      emit(held)

      expectValues(sampled(part, 14), { 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 1, REST, REST })
    end)

    test("a looped animator that keeps its value ends on its lane's last", function()
      setup()

      const part, held = ramp(true, 2)

      held:SetAttribute("ResetOnFinish", false)
      emit(held)

      expectValues(sampled(part, 10), { 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 1, 1, 1 })
    end)

    test("a count of 0 with no effect above it plays once", function()
      setup()

      const part, held = ramp(true, 0)

      emit(held)

      expectValues(sampled(part, 6), { 0.25, 0.5, 0.75, 1, REST, REST })
    end)

    test("a count of 0 plays the whole cycles that fit in the effect it sits under", function()
      setup(2.5)

      const part = ramp(true, 0)

      emit(part)

      expectValues(sampled(part, 10), { 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 1, REST, REST })
    end)

    test("a count plays on past the effect it sits under", function()
      setup(1.5)

      const part = ramp(true, 3)

      emit(part)

      expectValues(sampled(part, 13), { 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 1, REST })
    end)

    test("a count among the children of a piece is cut as the piece's own life ends", function()
      nesting(1.5, true)

      const model = harness.make("Model")
      const part, held = ramp(true, 3)

      part.Parent = model

      const finished = effects.emit(0, model).Finished

      expectValues(sampled(part, 8), { 0.25, 0.5, 0.75, 0, 0.25, REST, REST, REST })
      expect(finished:getStatus()).toBe("Resolved")

      -- one whose delay ends after the cut plays once, as one that does not loop
      held:SetAttribute("EmitDelay", 2)

      const late = effects.emit(0, model).Finished

      expectValues(sampled(part, 13), { REST, REST, REST, REST, REST, REST, REST, 0.25, 0.5, 0.75, 1, REST, REST })
      expect(late:getStatus()).toBe("Resolved")
    end)

    test("a count among the children of an effect that only waits for them plays out", function()
      nesting(1.5, false)

      const model = harness.make("Model")
      const part = ramp(true, 3)

      part.Parent = model

      const env = effects.emit(0, model)

      expectValues(sampled(part, 13), { 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 1, REST })
      env:Clear()
    end)

    test("a loop ends with the cycle its target was destroyed in, though every write still lands", function()
      setup()

      const part, held = ramp(true, 50)
      const em = emit(held)

      expectValues(sampled(part, 5), { 0.25, 0.5, 0.75, 0, 0.25 })
      harness.destroy(part)

      expectValues(sampled(part, 5), { 0.5, 0.75, REST, REST, REST })
      expect(em.done).toBe(true)
    end)

    test("its delay comes out of the room its cycles fit in", function()
      setup(2.5)

      const part, held = ramp(true, 0)

      held:SetAttribute("EmitDelay", 1)
      emit(part)

      -- 1.5 seconds are left, which one cycle fits in
      expectValues(sampled(part, 9), { REST, REST, REST, 0.25, 0.5, 0.75, 1, REST, REST })
    end)

    test("beside an end lane the cycles stop where that lane begins, and it plays in its place", function()
      setup(4)

      const part = ramp(true, 5, { { kind = "tween", chain = true, duration = 1, finish = value.lit(0) } })

      emit(part)

      expectValues(
        sampled(part, 16),
        { 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 1, 0.75, 0.5, 0.25, 0 }
      )
    end)

    test("beside an end lane a count below what fits holds the lane's end until that lane", function()
      setup(4)

      const part = ramp(true, 2, { { kind = "tween", chain = true, duration = 1, finish = value.lit(0) } })

      emit(part)

      expectValues(sampled(part, 16), { 0.25, 0.5, 0.75, 0, 0.25, 0.5, 0.75, 1, 1, 1, 1, 1, 0.75, 0.5, 0.25, 0 })
    end)

    test("its duration counts every cycle, read with an emit or with none", function()
      setup()

      const _, held = ramp(true, 3)
      const ctx = { ref = held, obj = held }

      const function both(attrs: any): (number, number)
        return animator.duration(ctx, attrs), play.duration(ctx, attrs)
      end

      local a, b = both({ Property = "Transparency", EmitDelay = 0.5, Loop = true, LoopCount = 3 })

      expect(a).toBe(3.5)
      expect(b).toBe(3.5)

      a, b = both({ Property = "Transparency", EmitDelay = 0.5, Loop = false, LoopCount = 3 })

      expect(a).toBe(1.5)
      expect(b).toBe(1.5)

      a, b = both({ Property = "Transparency", EmitDelay = 0.5, Loop = true, LoopCount = 0 })

      expect(a).toBe(1.5)
      expect(b).toBe(1.5)
    end)
  end)
end)
