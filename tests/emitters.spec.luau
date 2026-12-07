local harness = require("@tests/harness")
local mod = require("@mod/mod")
local knob = require("@mod/knob")
local mods = require("@mod/mods")
local clock = require("@mod/clock")
local codec = require("@mod/modifier_codec")
local frame = require("@mod/modifier_frame")
local value = require("@mod/value")
local curve = require("@mod/curve")
local tween = require("@mod/tween")
local curves = require("@mod/curves")
local reader = require("@mod/reader")
local utility = require("@mod/utility")
local emitters = require("@root/emitters")
local animator = require("@vfx/animator")
local lifetime = require("@mod/lifetime")
local registry = require("@mod/registry")
local pool = require("@srv/pool")
local fake_pool = require("@tests/fake_pool")
local test, expect = harness.test, harness.expect

frame.configure(harness.fakeEncoding, harness.fakeCompression)

-- a value written to a property comes back single precision, so a comparison
-- here is looser than one against a number the reader never wrote anywhere
local EPSILON = 1e-6

local function noop() end

local function near(a: number, b: number): boolean
  return math.abs(a - b) < EPSILON
end

local function module(id: string, classifier: string, extra: { [string]: any }?)
  local m = {
    id = id,
    display = { name = id, order = 10 },
    classifier = classifier,
    attributes = {},
    properties = {},
    emit = noop,
  }

  for k, v in extra or {} do
    m[k] = v
  end

  return m
end

-- an emit of a root, the way the effects service makes one: the root goes
-- through the dispatcher with its own module, then every hit the scan returns
-- with the module it was classified as, which for a legacy tween child is none
local function emit(root: Instance)
  local em = lifetime.emit(nil)
  local shared = { unc = {}, ref = {}, held = {} }
  local claimant = registry.of(root)

  local function dispatch(obj: Instance, effect: registry.Module?)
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

local function framed(obj: Instance, source: string, name: string, queue: { any })
  obj:SetAttribute(mods.attrName(source, name), frame.frame(codec.encode({ v = 1, queue = queue })))
end

local function tweener(parent: Instance, name: string, startV: any, endV: any, duration: number): Instance
  local child = harness.make("RayValue", parent)
  child.Name = name
  child:SetAttribute("_START_VALUE", startV)
  child:SetAttribute("_END_VALUE", endV)
  child:SetAttribute("Duration", duration)

  return child
end

harness.suite(function()
  harness.describe("the legacy tween child", function()
    test("one under a plain part under an emitted folder drives its target", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()

      local root = harness.make("Folder")
      local part = harness.make("Part", root)

      tweener(part, "Transparency", 0, 1, 1)

      emit(root)

      expect(part.Transparency).toBe(0)

      harness.render(0.5)

      expect(near(part.Transparency, 0.5)).toBe(true)
    end)

    -- v2 read the target's own value as the tween began when the child named
    -- no _START_VALUE, and went back to that value at the end
    test("one naming no start runs from what its target holds", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()

      local root = harness.make("Folder")
      local part = harness.make("Part", root)

      part.Transparency = 0.2

      local child = harness.make("RayValue", part)
      child.Name = "Transparency"
      child:SetAttribute("_END_VALUE", 1)
      child:SetAttribute("Duration", 1)

      emit(root)

      harness.render(0.5)

      expect(near(part.Transparency, 0.6)).toBe(true)

      harness.render(0.5)

      expect(near(part.Transparency, 1)).toBe(true)

      harness.render(0.1)

      expect(near(part.Transparency, 0.2)).toBe(true)
    end)

    -- a card reads an animator's duration with no emit, and the declaration
    -- answers it there without its play module: the two must agree
    test("an animator's duration read with no emit is what its play module answers", function()
      local play = require("@root/play/animator") :: any
      local held = harness.make("RayValue", harness.make("Part"))

      held:AddTag(utility.PROPERTY_ANIMATOR_TAG)

      local function both(property: string, delay: number): (number, number)
        local attrs = { Property = property, EmitDelay = delay }
        local ctx = { ref = held, obj = held }

        return animator.duration(ctx, attrs), play.duration(ctx, attrs)
      end

      local a, b = both("", 0.5)

      expect(a).toBe(b)

      held:SetAttribute(
        mods.attrName("property", "Transparency"),
        frame.frame(codec.encode({
          lanes = {
            start = {
              { kind = "tween", chain = true, duration = 1.5, finish = value.lit(1) },
              { kind = "delay", duration = 0.25 },
            },
            ["end"] = { { kind = "tween", chain = true, duration = 2, finish = value.lit(0) } },
          },
        }))
      )

      a, b = both("Transparency", 0.5)

      expect(a).toBe(b)
      expect(a > 0.5).toBe(true)
    end)

    -- an earlier plugin made such a child a Property Animator holding a tween
    -- with no start and no chain, which held the target until halfway and then
    -- jumped to the end
    test("an animator stored with no start by an earlier plugin runs from what its target holds", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(animator :: any)
      harness.reset()

      local root = harness.make("Folder")
      local part = harness.make("Part", root)

      part.Transparency = 0.2

      local held = harness.make("RayValue", part)
      held.Name = "Transparency"
      held:AddTag(utility.PROPERTY_ANIMATOR_TAG)
      held:SetAttribute("Property", "Transparency")

      held:SetAttribute(
        mods.attrName("property", "Transparency"),
        frame.frame(codec.encode({
          lanes = {
            start = {
              {
                kind = "tween",
                chain = false,
                parallel = true,
                duration = 1,
                finish = value.lit(1),
                reset = true,
              },
            },
          },
        }))
      )

      emit(root)

      harness.render(0.25)

      expect(near(part.Transparency, 0.4)).toBe(true)

      harness.render(0.25)

      expect(near(part.Transparency, 0.6)).toBe(true)
    end)

    -- a step added between frames is handed only the time since it was added,
    -- none when the emit lands as its frame is due, which is where the editor's
    -- button and keybind land. such a frame ended the animator's driver before
    -- its first write, so most emits from the editor played nothing
    test("an animator emitted as its frame is due plays its lane", function()
      harness.realTime(function(at: (seconds: number) -> ())
        registry.clear()
        registry.configure({ query = harness.query })
        registry.register(animator :: any)
        harness.reset()

        const part = harness.make("Part") :: any
        const held = harness.make("RayValue", part)

        part.Transparency = 0.5
        held:AddTag(utility.PROPERTY_ANIMATOR_TAG)
        held:SetAttribute("Property", "Transparency")

        framed(held, "property", "Transparency", {
          { kind = "tween", chain = false, duration = 1, start = value.lit(1), finish = value.lit(0) },
        })

        harness.render(0.25)
        at(0.25)
        emit(held)
        harness.render(0.25)

        expect(part.Transparency).toBe(1)

        at(0.5)
        harness.render(0.25)

        expect(near(part.Transparency, 0.75)).toBe(true)
      end)
    end)

    test("an animator holds its value through a pause and plays on after it", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(animator :: any)
      harness.reset()

      const part = harness.make("Part") :: any
      const held = harness.make("RayValue", part)

      held:AddTag(utility.PROPERTY_ANIMATOR_TAG)
      held:SetAttribute("Property", "Transparency")

      framed(held, "property", "Transparency", {
        { kind = "tween", chain = false, duration = 1, start = value.lit(0), finish = value.lit(1) },
      })

      emit(held)
      harness.render(0.25)
      clock.setGlobalPaused(true)
      harness.render(0.25)
      harness.render(0.25)

      -- read before the clock goes back, so a failed check never leaves every
      -- later spec on a paused clock
      const paused = part.Transparency

      clock.setGlobalPaused(false)

      expect(near(paused, 0.25)).toBe(true)

      harness.render(0.25)

      expect(near(part.Transparency, 0.5)).toBe(true)
    end)

    test("one naming no start whose end is not of its target's type does not throw", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()

      local root = harness.make("Folder")
      local part = harness.make("Part", root)

      part.Transparency = 0.2

      local child = harness.make("RayValue", part)
      child.Name = "Transparency"
      child:SetAttribute("_END_VALUE", harness.datatypes.Vector3.new(1, 2, 3))
      child:SetAttribute("Duration", 1)

      local warnings = harness.captureWarnings(function()
        emit(root)
        harness.render(0.25)
      end)

      -- v2 played nothing for it, and a lerp between the two would throw
      expect(#warnings).toBe(0)

      expect(near(part.Transparency, 0.2)).toBe(true)
    end)

    test("one under an instance whose module declares no row for it drives it", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(module("trail", "Trail"))
      harness.reset()

      local root = harness.make("Folder")
      local trail = harness.make("Trail", root)

      tweener(trail, "Lifetime", 1, 5, 1)

      emit(root)

      harness.render(0.25)

      expect(near(trail.Lifetime, 2)).toBe(true)

      harness.render(0.25)

      expect(near(trail.Lifetime, 3)).toBe(true)
    end)

    test("one naming a mod row of its parent's module leaves the template alone", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(module("sound", "Sound", { properties = { Volume = knob():mod() } }))
      harness.reset()

      local root = harness.make("Folder")
      local sound = harness.make("Sound", root)

      tweener(sound, "Volume", 1, 0.1, 1)

      local before = sound.Volume

      emit(root)

      harness.render(0.5)
      harness.render(0.5)

      -- the row on the read carries the child's queue, so the clone an effect
      -- makes fades; the template it was authored on is never driven
      local _, props = registry.read(sound)

      expect(sound.Volume).toBe(before)
      expect(props.Volume.animated).toBe(true)
      expect(near(props.Volume.at(0), 1)).toBe(true)
    end)

    -- a child's EmitDelay is a wall clock wait its speed ramp never touches, so
    -- the ramp starts once that wait is up. the delay is read from the child's
    -- own queue alone: a merged row of children never reaches the driver
    test("a speed ramp starts after its own child's delay", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()

      local root = harness.make("Folder")
      local part = harness.make("Part", root)

      local child = tweener(part, "Transparency", 0, 1, 1)
      child:SetAttribute("EmitDelay", 0.5)
      child:SetAttribute("Speed_Start", 2)
      child:SetAttribute("Speed_End", 2)

      emit(root)

      -- half a second of plain frames waits the delay out, leaving the tween
      -- where it begins, and the ramp's first doubled frame runs half of it
      for _ = 1, 2 do
        harness.render(0.25)
      end

      expect(near(part.Transparency, 0)).toBe(true)

      harness.render(0.25)

      expect(near(part.Transparency, 0.5)).toBe(true)
    end)

    -- in a queue that plays in turn, an entry carrying a speed ramp starts where
    -- the entry before it ends, and its ramp waits that long at plain frame time
    test("a speed ramp on a later entry waits out the entries before it", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(module("piece", "Part"))
      harness.reset()

      local part = harness.make("Part")
      local queue = {
        { kind = "tween", chain = false, duration = 1, start = value.lit(0), finish = value.lit(0.5) },
        {
          kind = "tween",
          chain = false,
          duration = 1,
          start = value.lit(0.5),
          finish = value.lit(1),
          speed = { start = 2, finish = 2, duration = 1, curve = curves.linear() },
        },
      }

      expect(codec.decode(codec.encode({ lanes = { start = queue } })).lanes.start[2].speed.start).toBe(2)

      framed(part, "property", "Transparency", queue)

      local em = lifetime.emit(nil)

      lifetime.run(lifetime.effect(em, 0, nil), function(scope)
        emitters.dispatch(part, scope, { unc = {}, ref = {}, held = {} }, registry.get("piece"))
      end)

      lifetime.seal(em)

      -- the first second passes at plain frames: half of it leaves the first
      -- entry half done, the whole of it done
      for _ = 1, 2 do
        harness.render(0.25)
      end

      expect(near(part.Transparency, 0.25)).toBe(true)

      for _ = 1, 2 do
        harness.render(0.25)
      end

      expect(near(part.Transparency, 0.5)).toBe(true)

      -- then the ramp doubles the clock over the second entry
      harness.render(0.25)

      expect(near(part.Transparency, 0.75)).toBe(true)
    end)

    -- a randomizer's give-back is deferred a frame, and dispatch is handed
    -- what an effect copied from the pool (a mesh's, a bezier's or a
    -- shockwave piece's emitNested), which can end first. A copy holding a
    -- randomizer has a child, so the pool clones it whole for its holder and
    -- destroys it as the holder lets go: no other effect ever takes it, and
    -- the late give-back lands on a copy nobody holds
    test("a randomizer's late give-back never lands on a pooled copy another effect took", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()

      local fake = fake_pool.start({ Part = { "Transparency" } })
      local source = harness.make("Part")

      source.Transparency = 0.5

      local child = tweener(source, "Transparency", 0.9, 0.9, 1)
      child:AddTag("PropertyRandomizer")

      local first = {}
      local copy = pool.take(first, source) :: any

      emit(copy)

      expect(near(copy.Transparency, 0.9)).toBe(true)

      -- the piece ends before the next frame, where the give-back waits
      lifetime.releasePlain(first)

      local second = {}
      local again = pool.take(second, source) :: any

      expect(again ~= copy).toBe(true)
      expect(copy.Parent).toBe(nil)

      task.wait()
      harness.render(0.1)

      expect(again.Transparency).toBe(0.5)

      lifetime.releasePlain(second)
      fake_pool.stop(fake)
    end)

    -- lightning's Head mode takes its first segment alone, a single the
    -- pool keeps on its stack, moves the nested children onto it and emits
    -- them from it: a randomizer there writes the stacked piece, which the
    -- bolt's end gives back and another effect can take in the same frame.
    -- The randomizer's writer, still on the piece and of a higher priority
    -- than the new holder's, held it a frame against the new holder's writes
    test("a randomizer on a stacked piece lets it go with the piece, before another effect takes it", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()

      local fake = fake_pool.start({ Part = { "Transparency" } })
      local source = harness.make("Part")

      source.Transparency = 0.5

      local randomizer = tweener(source, "Transparency", 0.9, 0.9, 1)
      randomizer:AddTag("PropertyRandomizer")

      local function emitAt(root: Instance, priority: number)
        local em = lifetime.emit(nil)
        em.priority = priority

        lifetime.run(lifetime.effect(em, 0, nil), function(scope)
          emitters.dispatch(root, scope, { unc = {}, ref = {}, held = {} }, registry.of(root))
        end)

        for _, hit in registry.scan(root, registry.of(root)) do
          lifetime.run(lifetime.effect(em, 0, nil), function(scope)
            emitters.dispatch(hit.instance, scope, { unc = {}, ref = {}, held = {} }, hit.effect)
          end)
        end

        lifetime.seal(em)
      end

      local first = {}
      local whole = pool.take(first, source) :: any
      local piece = pool.take(first, source, true) :: any

      for _, child in whole:GetChildren() do
        child.Parent = piece
      end

      emitAt(piece, 1)

      expect(near(piece.Transparency, 0.9)).toBe(true)

      lifetime.releasePlain(first)

      local second = {}
      local again = pool.take(second, source, true) :: any

      expect(again).toBe(piece)

      local own = tweener(again, "Transparency", 0.2, 0.2, 1)
      own:AddTag("PropertyRandomizer")

      emitAt(again, 0)

      expect(near(again.Transparency, 0.2)).toBe(true)

      -- a frame on, the new holder's own randomizer gives back what the
      -- piece was when it took it, and nothing of the last use is left
      task.wait()
      harness.render(0.1)

      expect(near(again.Transparency, 0.5)).toBe(true)

      lifetime.releasePlain(second)
      fake_pool.stop(fake)
    end)

    test("a randomizer is drawn once, by the prologue of the dispatch that finds it", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()

      local root = harness.make("Folder")
      local part = harness.make("Part", root)

      local child = tweener(part, "Transparency", 0.2, 0.2, 1)
      child:AddTag("PropertyRandomizer")

      emit(root)

      expect(near(part.Transparency, 0.2)).toBe(true)

      part.Transparency = 0

      -- the drive arm of the same dispatch refuses a randomizer, so the draw
      -- above is the only write it makes
      local em = lifetime.emit(nil)

      lifetime.run(lifetime.effect(em, 0, nil), function(scope)
        emitters.legacy_child(child :: any, scope)
      end)

      harness.render(0.5)

      expect(part.Transparency).toBe(0)
    end)
  end)

  -- a lone stored tween an earlier plugin converted is marked seedable: a piece
  -- that owns its start takes the effect's, and a row read with none of its
  -- own starts where the row rests, as the v2 child did
  harness.describe("an old tween naming no start on an effect's row", function()
    local function rowModule()
      return module("piece", "Part", {
        attributes = { Ramp = knob(1):mod(mod.from(0):duration(1)) },
      })
    end

    local function stored(chain: boolean): Instance
      harness.reset()

      local part = harness.make("Part")

      framed(part, "attribute", "Ramp", {
        {
          kind = "tween",
          chain = chain,
          parallel = true,
          duration = 1,
          finish = value.lit(5),
          reset = true,
          seedable = true,
        },
      })

      return part
    end

    local function ramp(m: any, part: Instance): any
      local attrs = reader.resolve(m, { ref = part, obj = part, effect = m } :: any)

      return attrs.Ramp
    end

    test("a stored one runs from the row's rest, and from the effect's start on a seeded piece", function()
      local m = rowModule()
      local track = ramp(m, stored(false))

      expect(near(track.at(0.5), 3)).toBe(true)
      expect(near(track(2).at(0.5), 2.5)).toBe(true)
    end)

    test("one its author chained keeps the chain on a seeded piece", function()
      local m = rowModule()
      local track = ramp(m, stored(true))

      expect(near(track(2).at(0.5), 3.5)).toBe(true)
    end)

    test("an unconverted child runs from the row's rest, and from the effect's start on a seeded piece", function()
      harness.reset()

      local m = rowModule()
      local part = harness.make("Part")
      local child = harness.make("RayValue", part)
      child.Name = "Ramp"
      child:AddTag("AttributeTweener")
      child:SetAttribute("_END_VALUE", 5)
      child:SetAttribute("Duration", 1)

      local track = ramp(m, part)

      expect(near(track.at(0.5), 3)).toBe(true)
      expect(near(track(2).at(0.5), 2.5)).toBe(true)
    end)

    test("a child whose end is not of the row's type is skipped, a seeded piece too", function()
      harness.reset()

      local m = rowModule()
      local plain = harness.make("Part")
      local part = harness.make("Part")
      local child = harness.make("RayValue", part)
      child.Name = "Ramp"
      child:AddTag("AttributeTweener")
      child:SetAttribute("_END_VALUE", harness.datatypes.Vector3.new(1, 2, 3))
      child:SetAttribute("Duration", 1)

      local expected = ramp(m, plain)
      local track = ramp(m, part)

      for _, t in { 0, 0.25, 0.5, 1 } do
        expect(track.at(t)).toBe(expected.at(t))
        expect(track(2).at(t)).toBe(expected(2).at(t))
      end
    end)
  end)

  harness.describe("a driven target", function()
    -- a part with a panel queue of its own, dispatched as an emit of its own
    local function driven(): Instance
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(module("piece", "Part"))
      harness.reset()

      local part = harness.make("Part")

      part.Transparency = 0.25

      framed(part, "property", "Transparency", {
        { kind = "tween", chain = false, duration = 1, start = value.lit(0), finish = value.lit(1) },
      })

      return part
    end

    local function dispatchOn(obj: Instance): lifetime.emit
      local em = lifetime.emit(nil)

      lifetime.run(lifetime.effect(em, 0, nil), function(scope)
        emitters.dispatch(obj, scope, { unc = {}, ref = {}, held = {} }, registry.get("piece"))
      end)

      lifetime.seal(em)

      return em
    end

    local function seconds(total: number)
      for _ = 1, math.round(total / 0.25) do
        harness.render(0.25)
      end
    end

    test("a panel queue on a property puts the authored value back once its emit ends", function()
      local part = driven()
      local em = dispatchOn(part)

      seconds(0.5)

      expect(near(part.Transparency, 0.5)).toBe(true)

      seconds(1.5)

      expect(em.done).toBe(true)
      expect(near(part.Transparency, 0.25)).toBe(true)
    end)

    test("a panel queue keeps time with the module's own tween over the same span", function()
      const steps: { number } = {}
      const piece = module("piece", "Part", {
        emit = function(ctx: any)
          tween.wait(ctx.scope, curve.new(1, "linear"), function(alpha: number)
            table.insert(steps, alpha)
          end)
        end,
      })

      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(piece)
      harness.reset()

      const part = harness.make("Part")

      framed(part, "property", "Transparency", {
        { kind = "tween", chain = false, duration = 1, start = value.lit(0), finish = value.lit(1) },
      })

      dispatchOn(part)

      -- the tween's first value is written at the emit, every other one a frame
      for k = 1, 59 do
        harness.render(1 / 60)

        expect(math.abs(part.Transparency - steps[k + 1]) < 1e-5).toBe(true)
      end
    end)

    test("a panel queue starts with the emit after the effect's EmitDelay, in time with the module's tween", function()
      const steps: { number } = {}
      const piece = module("piece", "Part", {
        attributes = { EmitDelay = knob(0) },
        emit = function(ctx: any, attrs: any)
          lifetime.wait(ctx.scope, attrs.EmitDelay)
          tween.wait(ctx.scope, curve.new(1, "linear"), function(alpha: number)
            table.insert(steps, alpha)
          end)
        end,
      })

      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(piece)
      harness.reset()

      const part = harness.make("Part")

      part.Transparency = 0.9
      part:SetAttribute("EmitDelay", 0.5)

      framed(part, "property", "Transparency", {
        { kind = "tween", chain = false, duration = 1, start = value.lit(0), finish = value.lit(1) },
      })

      dispatchOn(part)

      -- the delay leaves the authored value alone
      while #steps == 0 do
        expect(near(part.Transparency, 0.9)).toBe(true)

        harness.render(1 / 60)
      end

      -- the module emitted on the frame the delay ran out, and the lane plays
      -- with its tween from there to the end
      while steps[#steps] < 1 do
        expect(math.abs(part.Transparency - steps[#steps]) < 1e-5).toBe(true)

        harness.render(1 / 60)
      end

      expect(#steps).toBe(61)
      expect(math.abs(part.Transparency - 1) < 1e-5).toBe(true)
    end)

    test("a lane shorter than a frame shows its value for a frame before it puts the property back", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(module("piece", "Part"))
      harness.reset()

      const part = harness.make("Part")

      part.Transparency = 0.25

      framed(part, "property", "Transparency", {
        { kind = "tween", chain = false, duration = 0.01, start = value.lit(1), finish = value.lit(1) },
      })

      dispatchOn(part)

      harness.render(1 / 60)

      expect(near(part.Transparency, 1)).toBe(true)

      harness.render(1 / 60)

      expect(near(part.Transparency, 0.25)).toBe(true)
    end)

    test("two overlapping emits of one panel queue hand the property over and the last puts it back", function()
      local part = driven()
      local first = dispatchOn(part)

      seconds(0.5)

      local second = dispatchOn(part)

      seconds(0.75)

      -- the first has ended, and the second carries on from where it is
      expect(first.done).toBe(true)
      expect(second.done).toBe(false)
      expect(part.Transparency > 0.3 and part.Transparency < 0.95).toBe(true)

      seconds(1.5)

      expect(second.done).toBe(true)
      expect(near(part.Transparency, 0.25)).toBe(true)
    end)

    test("a legacy child with ResetOnFinish false keeps its last value", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()

      local root = harness.make("Folder")
      local part = harness.make("Part", root)

      part.Transparency = 0.25

      local child = tweener(part, "Transparency", 0, 1, 1)

      child:SetAttribute("ResetOnFinish", false)

      emit(root)
      seconds(2)

      expect(near(part.Transparency, 1)).toBe(true)
    end)

    test("a legacy child that resets goes back to its authored start value", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()

      local root = harness.make("Folder")
      local part = harness.make("Part", root)

      part.Transparency = 0.25

      tweener(part, "Transparency", 0.4, 1, 1)

      emit(root)
      seconds(2)

      expect(near(part.Transparency, 0.4)).toBe(true)
    end)
  end)

  harness.describe("the dispatcher", function()
    test("a constant emit reads and emits the module alone, where a plain one draws and drives too", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(module("piece", "Part"))
      harness.reset()

      -- a piece carrying both halves of the prologue: a randomizer child to
      -- draw and a queue of its own for the applier to start
      local function fixture(): Instance
        local part = harness.make("Part")
        local child = tweener(part, "Transparency", 0.7, 0.7, 1)
        child:AddTag("PropertyRandomizer")

        framed(part, "property", "Transparency", {
          { kind = "tween", chain = false, duration = 1, start = value.lit(0), finish = value.lit(1) },
        })

        return part
      end

      local function dispatch(obj: Instance, constant: boolean?)
        local em = lifetime.emit(nil)

        lifetime.run(lifetime.effect(em, 0, nil), function(scope)
          emitters.dispatch(obj, scope, { unc = {}, ref = {}, held = {} }, registry.get("piece"), constant)
        end)

        lifetime.seal(em)
      end

      local ticked = fixture()
      dispatch(ticked, true)

      expect(ticked.Transparency).toBe(0)

      for _ = 1, 3 do
        harness.render(0.25)
      end

      expect(ticked.Transparency).toBe(0)

      local emitted = fixture()
      dispatch(emitted, nil)

      expect(near(emitted.Transparency, 0.7)).toBe(true)

      for _ = 1, 2 do
        harness.render(0.25)
      end

      expect(near(emitted.Transparency, 0.5)).toBe(true)
    end)

    -- a trail the custom effect mine classifies, mirroring `reflect`, with a
    -- panel queue on two of its properties and on an attribute, half way
    -- through all three once the answer is read
    local function reflecting(reflect: any, extra: { [string]: any }?): Instance
      local mine = module("mine", "Trail.Mine", extra)

      mine.display = { name = "mine", order = 10, reflect = reflect }

      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(mine, true)
      harness.reset()

      local root = harness.make("Folder")
      local trail = harness.make("Trail", root)

      trail:AddTag("Mine")
      trail.Lifetime = 2
      trail.MaxLength = 4
      trail:SetAttribute("Spread", 4)

      local queue = {
        { kind = "tween", chain = false, duration = 1, start = value.lit(0), finish = value.lit(1) },
      }

      framed(trail, "property", "Lifetime", queue)
      framed(trail, "property", "MaxLength", queue)
      framed(trail, "attribute", "Spread", queue)

      emit(root)

      for _ = 1, 2 do
        harness.render(0.25)
      end

      return trail
    end

    test("a custom effect reflecting all plays a panel queue on any property it does not own", function()
      local trail = reflecting("all")

      expect(near(trail.Lifetime, 0.5)).toBe(true)
      expect(near(trail.MaxLength, 0.5)).toBe(true)
    end)

    test("a custom effect reflecting a list plays a listed property's queue and not another's", function()
      local trail = reflecting({ "Lifetime" })

      expect(near(trail.Lifetime, 0.5)).toBe(true)
      expect(trail.MaxLength).toBe(4)
    end)

    test("a custom effect never plays an attribute's queue, whatever it reflects", function()
      for _, reflect in { "all", { "Spread" } } :: { any } do
        local trail = reflecting(reflect)

        expect(trail:GetAttribute("Spread")).toBe(4)
      end
    end)

    test("a custom effect reflecting nothing plays no panel queue", function()
      local trail = reflecting(nil)

      expect(trail.Lifetime).toBe(2)
      expect(trail.MaxLength).toBe(4)
    end)

    test("a custom effect's own property rows are mirrored without reflect, and their panel queues play", function()
      local trail = reflecting(nil, { properties = { Lifetime = knob() } })

      expect(near(trail.Lifetime, 0.5)).toBe(true)
      expect(trail.MaxLength).toBe(4)
    end)

    test("a property a reflecting custom effect owns as a row is left to the row", function()
      local trail = reflecting("all", { properties = { MaxLength = knob():mod() } })

      expect(near(trail.Lifetime, 0.5)).toBe(true)
      expect(trail.MaxLength).toBe(4)
    end)

    test("a custom effect's instance runs none of the old format's leftovers on it", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(module("trail", "Trail"))
      registry.register(module("mine", "Trail.Mine"), true)
      harness.reset()

      local root = harness.make("Folder")
      local trail = harness.make("Trail", root)

      trail:AddTag("Mine")
      trail.Lifetime = 2
      trail.MaxLength = 4

      tweener(trail, "Lifetime", 1, 5, 1)

      local random = tweener(trail, "LightEmission", 0.7, 0.7, 1)

      random:AddTag("PropertyRandomizer")
      trail.LightEmission = 0.25

      framed(trail, "property", "MaxLength", {
        { kind = "tween", chain = false, duration = 1, start = value.lit(0), finish = value.lit(1) },
      })

      emit(root)

      for _ = 1, 4 do
        harness.render(0.25)
      end

      expect(trail.Lifetime).toBe(2)
      expect(trail.MaxLength).toBe(4)
      expect(trail.LightEmission).toBe(0.25)
    end)
  end)

  harness.describe("a decal's glow", function()
    test("claims names Color3 on a Color-mode decal", function()
      harness.reset()

      const decal = harness.make("Decal")

      expect(emitters.claims(decal)).toBe(nil)

      decal:SetAttribute("GlowMode", "Emissive")
      expect(emitters.claims(decal)).toBe(nil)

      decal:SetAttribute("GlowMode", "Color")
      expect(emitters.claims(decal)).toEqual({ Color3 = true })

      const animator = harness.make("RayValue", decal)

      animator:AddTag(utility.PROPERTY_ANIMATOR_TAG)
      animator:SetAttribute("Property", "Transparency")

      expect(emitters.claims(decal)).toEqual({ Color3 = true, Transparency = true })
    end)

    test("a Color-mode decal's Color3 queue is left to its mesh, where a plain decal plays it", function()
      registry.clear()
      registry.configure({ query = harness.query })
      harness.reset()

      const function played(mode: string?): Color3
        const decal = harness.make("Decal") :: any
        const white = harness.datatypes.Color3.new(1, 1, 1)
        const black = harness.datatypes.Color3.new(0, 0, 0)

        decal.Color3 = white
        decal:SetAttribute("GlowMode", mode)

        framed(decal, "property", "Color3", {
          { kind = "tween", chain = false, duration = 1, start = value.lit(black), finish = value.lit(black) },
        })

        const em = lifetime.emit(nil)

        lifetime.run(lifetime.effect(em, 0, nil), function(scope)
          emitters.dispatch(decal, scope, { unc = {}, ref = {}, held = {} }, nil)
        end)

        lifetime.seal(em)
        harness.render(0.25)

        return decal.Color3
      end

      expect(played(nil).R).toBe(0)
      expect(played("Color").R).toBe(1)
    end)
  end)
end)
