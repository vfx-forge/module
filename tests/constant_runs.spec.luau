const harness = require("@tests/harness")
const attr = require("@mod/attributes")
const mods = require("@mod/mods")
const codec = require("@mod/modifier_codec")
const frame = require("@mod/modifier_frame")
const value = require("@mod/value")
const utility = require("@mod/utility")
const effects = require("@srv/effects")
const registry = require("@mod/registry")
const fake_pool = require("@tests/fake_pool")
const lifetime = require("@mod/lifetime")
const standing = require("@mod/standing")
const enabled_effects = require("@srv/enabled_effects")
const test, expect = harness.test, harness.expect

const beam = require("@vfx/beam")
const animator = require("@vfx/animator")
const beamPlay = require("@root/play/beam") :: any
const animatorPlay = require("@root/play/animator") :: any

const NumberRange = harness.datatypes.NumberRange

frame.configure(harness.fakeEncoding, harness.fakeCompression)

-- nothing here is the DataModel, so the harness answers what is still in the place
animatorPlay.engine.alive = harness.alive

-- a value written to a property comes back single precision, and the frames
-- add up a tenth at a time
const EPSILON = 1e-4

-- one frame of the scheduler, a tenth of a second
const FRAME = 0.1

-- where the part an animator drives rests
const REST = 0.2

const function near(a: number, b: number): boolean
  return math.abs(a - b) < EPSILON
end

const function expectNear(label: string, got: number, want: number)
  expect(`{label}: {near(got, want)} {got}`).toBe(`{label}: true {got}`)
end

-- what each instance's standing run watches, which lune never fires: a spec
-- calls `edit` with the row it changed
const watching: { [Instance]: { (name: string, attribute: boolean) -> () } } = {}

const function edit(obj: Instance, name: string, v: any)
  attr.set(obj, name, v)

  for _, fn in watching[obj] or {} do
    fn(name, true)
  end
end

-- the beam and the animator registered on the effects service, a fake pool and
-- the passive loops started in Studio's edit mode, where every instance sits
-- where a loop may run. put back once `body` ends
const function staged(body: (fake: fake_pool.Fake) -> ())
  const protect = utility.protectParent
  const constructor = Instance
  const placed, moved = enabled_effects.placed, enabled_effects.moved
  const watch = standing.engine.watch
  const scope = {}

  table.clear(watching)

  standing.engine.watch = function(obj: Instance, fn: (name: string, attribute: boolean) -> ())
    watching[obj] = watching[obj] or {}
    table.insert(watching[obj], fn)

    -- a real disconnect, so a watch let go too early misses the edit
    return {
      {
        Disconnect = function()
          const list = watching[obj]
          const at = if list ~= nil then table.find(list, fn) else nil

          if at ~= nil then
            table.remove(list :: { any }, at)
          end
        end,
      },
    }
  end

  registry.clear()
  registry.configure({ query = harness.query })
  harness.reset()
  effects.init({ setup = true } :: any)
  registry.register(beam)
  registry.register(animator)
  enabled_effects.init(scope, effects)

  utility.protectParent = function() end

  enabled_effects.placed = function()
    return true
  end

  enabled_effects.moved = function()
    return {} :: any
  end

  -- selene: allow(unscoped_variables, incorrect_standard_library_use)
  Instance = harness.datatypes.Instance

  const fake = fake_pool.start({})
  const ok, err = pcall(body, fake)

  enabled_effects.clear()
  utility.cleanupScope(scope)
  fake_pool.stop(fake)
  registry.clear()
  utility.protectParent = protect
  enabled_effects.placed, enabled_effects.moved = placed, moved
  standing.engine.watch = watch

  -- selene: allow(unscoped_variables, incorrect_standard_library_use)
  Instance = constructor

  if not ok then
    error(err, 0)
  end
end

const function tween(from: number?, to: number, duration: number): any
  return {
    kind = "tween",
    chain = from == nil,
    duration = duration,
    start = if from ~= nil then value.lit(from) else nil,
    finish = value.lit(to),
  }
end

const function lanes(obj: Instance, name: string, held: { [string]: { any } })
  obj:SetAttribute(mods.attrName("property", name), frame.frame(codec.encode({ lanes = held })))
end

-- a beam of a second whose Width0 grows from 0 to 2 over it and whose Width1
-- falls from 1 to 0 over the last quarter, its end lane: it repeats its
-- first three quarters
const function beamOf(attributes: { [string]: any }?): any
  const part = harness.make("Part")
  const b = harness.make("Beam", part) :: any

  b.Attachment0 = harness.make("Attachment", part)
  b.Attachment1 = harness.make("Attachment", part)
  b.Width0 = 1
  b.Width1 = 1

  b:SetAttribute("EffectDuration", NumberRange.new(1, 1))
  lanes(b, "Width0", { start = { tween(0, 2, 1) } })
  lanes(b, "Width1", { ["end"] = { tween(nil, 0, 0.25) } })

  for name, v in attributes or {} do
    b:SetAttribute(name, v)
  end

  -- cached, as lune fires no attribute signal and the loop hears its switch
  -- through the cache
  attr.cache(b)

  return b
end

-- every copy of `source` the pool has handed out
const function copies(fake: fake_pool.Fake, source: Instance): { any }
  const found = {}

  for _, inst in fake.folder:GetDescendants() do
    if inst:IsA("Beam") and inst ~= source then
      table.insert(found, inst)
    end
  end

  for _, inst in (source.Parent :: Instance):GetChildren() do
    if inst:IsA("Beam") and inst ~= source then
      table.insert(found, inst)
    end
  end

  return found
end

-- the one beam the run keeps up
const function shown(fake: fake_pool.Fake, source: Instance): any
  const found = copies(fake, source)

  expect(#found).toBe(1)

  return found[1]
end

-- frames until `seconds` have passed
const function run(seconds: number)
  for _ = 1, math.round(seconds / FRAME) do
    harness.render(FRAME)
  end
end

-- a part resting at REST and an animator under it whose start lane takes its
-- Transparency from 0 to 1 over a second and whose end lane takes it to 0.5
-- over half a second from wherever it stands
const function animated(attributes: { [string]: any }?): (any, Instance)
  const part = harness.make("Part") :: any
  const held = harness.make("RayValue", part)

  part.Transparency = REST
  held:AddTag(utility.PROPERTY_ANIMATOR_TAG)
  held:SetAttribute("Property", "Transparency")
  lanes(held, "Transparency", { start = { tween(0, 1, 1) }, ["end"] = { tween(nil, 0.5, 0.5) } })

  for name, v in attributes or {} do
    held:SetAttribute(name, v)
  end

  attr.cache(held)

  return part, held
end

harness.suite(function()
  harness.describe("a constant beam", function()
    test("repeats its timeline up to its end lanes while Enabled is on", function()
      staged(function(fake)
        const b = beamOf()

        enabled_effects.switch(b, true)

        -- the loop's first tick puts the beam up at the end of the first frame
        harness.render(FRAME)

        const copy = shown(fake, b)

        expectNear("start", copy.Width0, 0)

        -- a tenth in each frame, the cycle three quarters long
        for _, want in { 0.2, 0.4, 0.6, 0.8, 1, 1.2, 1.4, 0.1, 0.3 } do
          harness.render(FRAME)
          expectNear("width0", copy.Width0, want)
          expectNear("width1", copy.Width1, 1)
        end

        -- every later tick leaves the beam already up alone
        run(2)
        expect(#copies(fake, b)).toBe(1)
        expect(copy:HasTag(utility.ENABLED_VFX_TAG)).toBe(false)

        enabled_effects.switch(b, false)
        run(2)
        expect(#copies(fake, b)).toBe(0)
      end)
    end)

    test("switched off, plays out its cycle, then its end lanes once, and goes", function()
      staged(function(fake)
        const b = beamOf()

        enabled_effects.switch(b, true)
        harness.render(FRAME)

        const copy = shown(fake, b)

        -- one second in, a quarter into the second cycle
        run(1)
        expectNear("on", copy.Width0, 0.5)

        enabled_effects.switch(b, false)

        -- the cycle runs out to 1.5 s
        run(0.4)
        expectNear("cycle", copy.Width0, 1.3)
        expectNear("held", copy.Width1, 1)

        run(0.1)
        expectNear("cycle end", copy.Width0, 1.5)
        expectNear("end lane start", copy.Width1, 1)

        -- then the last quarter once: Width0 runs on, Width1 falls
        run(0.1)
        expectNear("tail", copy.Width0, 1.7)
        expectNear("falling", copy.Width1, 0.6)

        run(0.1)
        expectNear("tail", copy.Width0, 1.9)
        expectNear("falling", copy.Width1, 0.2)

        run(0.2)
        expect(#copies(fake, b)).toBe(0)
      end)
    end)

    test("a Duration keeps it on for that long, as Enabled does", function()
      staged(function(fake)
        const b = beamOf({ EmitDuration = 1 })
        const env = effects.emit(0, b)

        -- the window's first tick puts the beam up at once
        const copy = shown(fake, b)

        run(1)
        expectNear("on", copy.Width0, 0.5)
        expect(env.Finished:getStatus()).toBe("Started")

        -- the window shut a second in: the cycle runs out, then the end lanes
        run(0.5)
        expectNear("cycle end", copy.Width0, 1.5)

        run(0.4)
        expect(#copies(fake, b)).toBe(0)
        expect(env.Finished:getStatus()).toBe("Resolved")
      end)
    end)
    test("switched off inside its first cycle, plays that cycle out first", function()
      staged(function(fake)
        const b = beamOf()

        enabled_effects.switch(b, true)
        harness.render(FRAME)

        const copy = shown(fake, b)

        run(0.3)
        enabled_effects.switch(b, false)

        run(0.4)
        expectNear("cycle", copy.Width0, 1.4)

        -- past 0.75 s the end lane falls as the timeline runs on
        run(0.1)
        expectNear("tail", copy.Width0, 1.6)
        expectNear("falling", copy.Width1, 0.8)

        run(0.1)
        expectNear("tail", copy.Width0, 1.8)
        expectNear("falling", copy.Width1, 0.4)

        run(0.3)
        expect(#copies(fake, b)).toBe(0)
      end)
    end)

    test("an emit with a Duration of an enabled beam switches it off and keeps one copy up", function()
      staged(function(fake)
        const b = beamOf({ EmitDuration = 1 })

        enabled_effects.switch(b, true)
        harness.render(FRAME)
        run(0.3)

        const env = effects.emit(0, b)

        expect(attr.get(b, "Enabled", true)).toBe(false)

        -- the window's copy takes over from the loop's at once
        const copy = shown(fake, b)

        expectNear("start", copy.Width0, 0)

        for i = 1, 7 do
          harness.render(FRAME)
          expect(#copies(fake, b)).toBe(1)
          expectNear(`frame {i}`, copy.Width0, i * 0.2)
        end

        -- the window shuts a second in: its cycle runs out at 1.5 s, then the end lanes
        run(1.2)
        expect(#copies(fake, b)).toBe(0)
        expect(env.Finished:getStatus()).toBe("Resolved")
      end)
    end)

    test("switched on again while its last cycle runs out, puts one beam up in its place", function()
      staged(function(fake)
        const b = beamOf()

        enabled_effects.switch(b, true)
        harness.render(FRAME)

        const first = shown(fake, b)

        run(0.3)
        enabled_effects.switch(b, false)
        run(0.2)
        enabled_effects.switch(b, true)
        harness.render(FRAME)

        const again = shown(fake, b)

        expect(again ~= first).toBe(true)
        expectNear("start", again.Width0, 0)

        run(1)
        expect(#copies(fake, b)).toBe(1)

        enabled_effects.switch(b, false)
        run(2)
        expect(#copies(fake, b)).toBe(0)
      end)
    end)

    test("a row edited while it is up is taken up at the loop's next tick", function()
      staged(function(fake)
        const b = beamOf()

        enabled_effects.switch(b, true)
        harness.render(FRAME)

        const before = shown(fake, b)

        run(0.5)
        edit(
          b,
          mods.attrName("property", "Width0"),
          frame.frame(codec.encode({ lanes = { start = { tween(0, 4, 1) } } }))
        )
        run(0.3)

        const copy = shown(fake, b)

        expect(copy ~= before).toBe(true)

        const was = copy.Width0

        run(0.2)
        expectNear("the edited lane", copy.Width0 - was, 0.8)

        enabled_effects.switch(b, false)
        run(2)
        expect(#copies(fake, b)).toBe(0)
      end)
    end)

    test("overlapping Duration emits show the newest and leave nothing in its book once all have ended", function()
      staged(function(fake)
        const b = beamOf({ EmitDuration = 1 })

        for _ = 1, 5 do
          effects.emit(0, b)
          run(0.6)

          -- each window's copy takes over from the one before
          expect(#copies(fake, b)).toBe(1)
        end

        run(5)
        expect(#copies(fake, b)).toBe(0)
        expect(next(beamPlay.standing.tokens)).toBe(nil)
        expect(next(beamPlay.standing.instances)).toBe(nil)
      end)
    end)

    test("a long window displaced by a short one leaves only its mark, gone at the next run's end", function()
      staged(function(fake)
        const b = beamOf({ EmitDuration = 4 })
        const book = beamPlay.standing

        effects.emit(0, b)
        run(0.5)

        -- set behind the watch, so the first window's run is not edited
        attr.set(b, "EmitDuration", 1)
        effects.emit(0, b)
        expect(#copies(fake, b)).toBe(1)

        -- the short window's run ends while the long one still ticks, so
        -- its mark outlives both: a frozen mark, which holds nothing
        run(6)
        expect(#copies(fake, b)).toBe(0)
        expect(next(book.instances)).toBe(nil)

        local marks = 0

        for _, held in book.tokens do
          expect(held.obj).toBe(nil)
          marks += 1
        end

        expect(marks).toBe(1)

        -- the next run's end sweeps it, its loop long over
        effects.emit(0, b)
        run(3)
        expect(next(book.tokens)).toBe(nil)
        expect(next(book.marks)).toBe(nil)
      end)
    end)

    test("a modifier keeps time with the loop's Speed, with no gap before each cycle ends", function()
      staged(function(fake)
        const b = beamOf({ Speed = 0.5 })

        lanes(b, "Brightness", { start = { tween(0, 1.5, 0.75) } })
        attr.cache(b)

        enabled_effects.switch(b, true)
        harness.render(FRAME)

        const copy = shown(fake, b)

        -- the cycle lasts 1.5 s at half speed, the modifier with it
        for i = 1, 14 do
          harness.render(FRAME)
          expectNear(`half speed {i}`, copy.Brightness, i * 0.1)
        end

        enabled_effects.switch(b, false)
        run(4)
        expect(#copies(fake, b)).toBe(0)
      end)
    end)

    test("plays a modifier on a reflected property over each cycle, from its start each time", function()
      staged(function(fake)
        const b = beamOf()

        -- Brightness, which no row of the beam drives, rises over the cycle
        lanes(b, "Brightness", { start = { tween(0, 1.5, 0.75) } })
        attr.cache(b)

        enabled_effects.switch(b, true)
        harness.render(FRAME)

        const copy = shown(fake, b)

        -- the copy's own Brightness until the modifier's first write
        expectNear("up", copy.Brightness, 1)

        for i = 1, 7 do
          harness.render(FRAME)
          expectNear(`first cycle {i}`, copy.Brightness, i * 0.2)
        end

        -- the cycle wraps: the first cycle's modifier writes its end, and the
        -- next one starts over with no frame of the copy's own value between
        harness.render(FRAME)
        expectNear("wrap", copy.Brightness, 1.5)

        for i = 1, 7 do
          harness.render(FRAME)
          expectNear(`second cycle {i}`, copy.Brightness, i * 0.2)
        end

        harness.render(FRAME)
        expectNear("again", copy.Brightness, 0.2)

        enabled_effects.switch(b, false)
        run(2)
        expect(#copies(fake, b)).toBe(0)
      end)
    end)

    test("switched off, plays its modifier once more in the cycle it runs out", function()
      staged(function(fake)
        const b = beamOf()

        lanes(b, "Brightness", { start = { tween(0, 1.5, 0.75) } })
        attr.cache(b)

        enabled_effects.switch(b, true)
        harness.render(FRAME)

        const copy = shown(fake, b)

        -- two frames into the third cycle
        run(1.6)
        expectNear("on", copy.Brightness, 0.2)

        enabled_effects.switch(b, false)

        for i = 2, 7 do
          harness.render(FRAME)
          expectNear(`running out {i}`, copy.Brightness, i * 0.2)
        end

        harness.render(FRAME)
        expectNear("its end", copy.Brightness, 1.5)

        -- no cycle starts after it: the end lanes play with the copy's own
        harness.render(FRAME)
        expectNear("put back", copy.Brightness, 1)

        run(0.4)
        expect(#copies(fake, b)).toBe(0)
      end)
    end)

    test("a Duration plays its modifier once a cycle, as Enabled does", function()
      staged(function(fake)
        const b = beamOf({ EmitDuration = 1 })

        lanes(b, "Brightness", { start = { tween(0, 1.5, 0.75) } })
        attr.cache(b)

        const env = effects.emit(0, b)
        const copy = shown(fake, b)

        for i = 1, 7 do
          harness.render(FRAME)
          expectNear(`first cycle {i}`, copy.Brightness, i * 0.2)
        end

        harness.render(FRAME)
        expectNear("wrap", copy.Brightness, 1.5)

        harness.render(FRAME)
        expectNear("the next cycle", copy.Brightness, 0.2)

        run(1.2)
        expect(#copies(fake, b)).toBe(0)
        expect(env.Finished:getStatus()).toBe("Resolved")
      end)
    end)

    test("each cycle ends the last one's modifier, and an edit ends them all", function()
      staged(function(fake)
        const b = beamOf()

        -- ten seconds a cycle that lasts three quarters of one, so only the
        -- run ends each cycle's driver
        lanes(b, "Brightness", { start = { tween(0, 10, 10) } })
        attr.cache(b)

        -- every driver of the Brightness, by its effect
        const drivers: { any } = {}
        const write = lifetime.write

        lifetime.write = function(fx: any, obj: any, source: string, name: string, ...: any): any
          if name == "Brightness" then
            table.insert(drivers, fx)
          end

          return write(fx, obj, source, name, ...)
        end

        const function live(): number
          local count = 0

          for _, fx in drivers do
            if fx.state == lifetime.RUNNING then
              count += 1
            end
          end

          return count
        end

        const ok, err = pcall(function()
          enabled_effects.switch(b, true)
          harness.render(FRAME)

          const before = shown(fake, b)

          -- one driver a cycle, the last one's ended a frame past the wrap
          run(0.7)
          expect(live()).toBe(1)

          harness.render(FRAME)
          expect(live()).toBe(2)

          harness.render(FRAME)
          expect(live()).toBe(1)

          run(1.5)
          expect(#drivers).toBe(4)
          expect(live()).toBe(1)

          -- an edit ends the run and its driver with it, and the next tick's
          -- run starts one of its own
          edit(
            b,
            mods.attrName("property", "Brightness"),
            frame.frame(codec.encode({ lanes = { start = { tween(0, 5, 10) } } }))
          )
          run(0.3)

          const copy = shown(fake, b)

          expect(copy ~= before).toBe(true)
          expect(live()).toBe(1)

          -- the edited lane on the copy that took over, a frame past its
          -- first, which shows the copy's own
          harness.render(FRAME)

          const was = copy.Brightness

          harness.render(FRAME)
          expectNear("the edited modifier", copy.Brightness - was, 0.05)

          -- switched off, the run-out cycle's driver goes with the run
          enabled_effects.switch(b, false)
          run(2)
          expect(#copies(fake, b)).toBe(0)
          expect(live()).toBe(0)
        end)

        lifetime.write = write

        if not ok then
          error(err, 0)
        end
      end)
    end)
  end)

  harness.describe("a constant Property Animator", function()
    test("repeats its start lane while Enabled is on, its LoopCount aside", function()
      staged(function()
        const part, held = animated({ Loop = true, LoopCount = 1 })

        enabled_effects.switch(held, true)

        const seen = {}

        for _ = 1, 16 do
          harness.render(FRAME)
          table.insert(seen, part.Transparency)
        end

        -- the loop's first tick starts the run in the first frame, and its
        -- first write lands in the next
        expectNear("first frame", seen[1], REST)

        for i, want in { 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9 } do
          expectNear(`frame {i + 1}`, seen[i + 1], want)
        end

        -- the second cycle
        expectNear("again", seen[12], 0.1)
        expectNear("again", seen[16], 0.5)

        enabled_effects.switch(held, false)
        run(2)
        expectNear("rest", part.Transparency, REST)
      end)
    end)

    test("switched off, plays out its cycle, then its end lane once from where it stands", function()
      staged(function()
        const part, held = animated()

        -- a frame for the loop's first tick, then 1.2 s of the run
        enabled_effects.switch(held, true)
        run(1.3)
        expectNear("on", part.Transparency, 0.2)

        enabled_effects.switch(held, false)

        -- the cycle runs out at 2 s
        run(0.7)
        expectNear("cycle", part.Transparency, 0.9)

        run(0.1)
        expectNear("cycle end", part.Transparency, 1)

        -- then from 1 to 0.5 over half a second
        run(0.2)
        expectNear("end lane", part.Transparency, 0.8)

        run(0.3)
        expectNear("end lane end", part.Transparency, 0.5)

        -- and the property goes back
        run(0.2)
        expectNear("rest", part.Transparency, REST)
      end)
    end)

    test("a Duration keeps it on for that long, as Enabled does", function()
      staged(function()
        const part, held = animated({ EmitDuration = 0.5 })
        const env = effects.emit(0, held)

        -- the window's first tick starts the run at once, and the window shuts
        -- half a second in: the cycle runs out at 1 s, then the end lane
        run(0.9)
        expectNear("cycle", part.Transparency, 0.9)

        run(0.3)
        expectNear("tail", part.Transparency, 0.8)
        expect(env.Finished:getStatus()).toBe("Started")

        run(1)
        expectNear("rest", part.Transparency, REST)
        expect(env.Finished:getStatus()).toBe("Resolved")
      end)
    end)

    test("an emit with a Duration of an enabled animator switches it off and plays one run", function()
      staged(function()
        const part, held = animated({ EmitDuration = 0.5 })

        enabled_effects.switch(held, true)
        run(0.5)

        effects.emit(0, held)

        expect(attr.get(held, "Enabled", true)).toBe(false)

        const seen = {}

        for _ = 1, 9 do
          harness.render(FRAME)
          table.insert(seen, part.Transparency)
        end

        -- the window's run from the start, never handed back to the loop's
        for i, v in seen do
          expectNear(`frame {i}`, v, i * 0.1)
        end

        run(1)
        expectNear("rest", part.Transparency, REST)
      end)
    end)

    test("a lane edited while it is up is taken up at the loop's next tick", function()
      staged(function()
        const part, held = animated()

        enabled_effects.switch(held, true)
        run(0.6)

        lanes(held, "Transparency", { start = { tween(0, 0.5, 1) } })
        edit(
          held,
          mods.attrName("property", "Transparency"),
          held:GetAttribute(mods.attrName("property", "Transparency"))
        )
        run(0.3)

        expect(part.Transparency < 0.2).toBe(true)

        const was = part.Transparency

        run(0.2)
        expectNear("the edited lane", part.Transparency - was, 0.1)

        enabled_effects.switch(held, false)
        run(2)
        expectNear("rest", part.Transparency, REST)
      end)
    end)

    test("restarted by an edit, chains its lane from the rest value, not from the run it replaces", function()
      staged(function()
        const part, held = animated()

        enabled_effects.switch(held, true)
        run(0.8)
        expect(part.Transparency > 0.6).toBe(true)

        -- a lane with no start of its own runs from the value it is handed
        lanes(held, "Transparency", { start = { tween(nil, 1, 1) } })
        edit(
          held,
          mods.attrName("property", "Transparency"),
          held:GetAttribute(mods.attrName("property", "Transparency"))
        )
        run(0.3)

        -- a few tenths of the way from the rest to 1
        expect(part.Transparency > REST and part.Transparency < 0.5).toBe(true)

        enabled_effects.switch(held, false)
        run(3)
        expectNear("rest", part.Transparency, REST)
      end)
    end)

    test("its Property edited while it is up, animates only the new one and puts the old one back", function()
      staged(function()
        const part, held = animated()

        part.Reflectance = 0
        lanes(held, "Reflectance", { start = { tween(0, 1, 1) } })
        attr.cache(held)

        enabled_effects.switch(held, true)
        run(0.6)
        expect(part.Transparency > REST).toBe(true)

        edit(held, "Property", "Reflectance")
        run(0.4)

        expectNear("the old property at rest", part.Transparency, REST)
        expect(part.Reflectance > 0).toBe(true)

        -- and it stays there while the new one goes round
        const seen = part.Reflectance

        run(0.3)
        expectNear("still at rest", part.Transparency, REST)
        expect(part.Reflectance ~= seen).toBe(true)

        enabled_effects.switch(held, false)
        run(3)
        expectNear("rest", part.Reflectance, 0)
        expectNear("rest", part.Transparency, REST)
      end)
    end)

    test("its lanes cleared while it is up, ends the run that was playing", function()
      staged(function()
        const part, held = animated()

        enabled_effects.switch(held, true)
        run(0.6)
        expect(part.Transparency > REST).toBe(true)

        edit(held, mods.attrName("property", "Transparency"), nil)
        run(0.4)
        expectNear("back at rest", part.Transparency, REST)

        run(1)
        expectNear("still at rest", part.Transparency, REST)

        enabled_effects.switch(held, false)
        run(1)
        expectNear("rest", part.Transparency, REST)
      end)
    end)

    test("draws its start lane's randomizers again each cycle", function()
      staged(function()
        const part, held = animated()

        -- a start drawn between 0 and 0.5 each cycle, then up to 1. written
        -- through the cache, which the instance already sits in
        attr.set(
          held,
          mods.attrName("property", "Transparency"),
          frame.frame(codec.encode({
            lanes = {
              start = {
                {
                  kind = "tween",
                  chain = false,
                  duration = 1,
                  start = value.draw(0, 0.5),
                  finish = value.lit(1),
                },
              },
            },
          }))
        )

        enabled_effects.switch(held, true, { seed = 7 })

        -- one draw for the run puts every value on one line, read at the
        -- eleven tenths a cycle has: more than that means cycles drew again
        harness.render(FRAME)

        const distinct: { [number]: true } = {}
        local count = 0

        for _ = 1, 40 do
          harness.render(FRAME)

          const key = math.round(part.Transparency * 1000)

          if distinct[key] == nil then
            distinct[key] = true
            count += 1
          end
        end

        expect(count > 11).toBe(true)

        enabled_effects.switch(held, false)
        run(3)
      end)
    end)

    test("plays each cycle for as long as its own drawn duration, to its finish", function()
      staged(function()
        const part, held = animated()

        -- 0 to 1 over a duration drawn between 0.5 and 1.5 s each cycle
        attr.set(
          held,
          mods.attrName("property", "Transparency"),
          frame.frame(codec.encode({
            lanes = {
              start = {
                {
                  kind = "tween",
                  chain = false,
                  duration = 0.5,
                  durationMax = 1.5,
                  start = value.lit(0),
                  finish = value.lit(1),
                },
              },
            },
          }))
        )

        enabled_effects.switch(held, true, { seed = 3 })
        harness.render(FRAME)

        -- each cycle's samples, split where the value goes back
        const cycles: { { number } } = { {} }

        for _ = 1, 100 do
          harness.render(FRAME)

          const current = cycles[#cycles]
          const v = part.Transparency

          if #current > 0 and v < current[#current] then
            table.insert(cycles, { v })
          else
            table.insert(current, v)
          end
        end

        -- the first and the last may be cut by where the sampling began and
        -- ended; every whole one climbs one step a frame and wraps within a
        -- step of its finish, neither cut short nor held there
        expect(#cycles >= 6).toBe(true)

        const steps: { [number]: true } = {}
        local kinds = 0

        for c = 2, #cycles - 1 do
          const samples = cycles[c]
          const step = samples[3] - samples[2]

          for k = 3, #samples do
            expectNear(`cycle {c} step {k}`, samples[k] - samples[k - 1], step)
          end

          const reached = samples[#samples] + step

          expect(`cycle {c} ran to its finish: {reached >= 1 - EPSILON} {reached}`).toBe(
            `cycle {c} ran to its finish: true {reached}`
          )

          const key = math.round(step * 1000)

          if steps[key] == nil then
            steps[key] = true
            kinds += 1
          end
        end

        -- and the draws gave the cycles more than one length
        expect(kinds > 1).toBe(true)

        enabled_effects.switch(held, false)
        run(3)
        expectNear("rest", part.Transparency, REST)
      end)
    end)

    test("a drawn cycle shorter than a frame never shows its end lane while it runs", function()
      staged(function()
        const part, held = animated()

        -- cycles drawn down to a sliver of a frame, and an end lane far
        -- above anything the start lane reaches
        attr.set(
          held,
          mods.attrName("property", "Transparency"),
          frame.frame(codec.encode({
            lanes = {
              start = {
                {
                  kind = "tween",
                  chain = false,
                  duration = 0.005,
                  durationMax = 0.3,
                  start = value.lit(0),
                  finish = value.lit(1),
                },
              },
              ["end"] = { tween(nil, 50, 0.5) },
            },
          }))
        )

        enabled_effects.switch(held, true, { seed = 3 })

        local stray = 0

        for _ = 1, 400 do
          harness.render(FRAME)

          if part.Transparency > 1 + EPSILON then
            stray += 1
          end
        end

        expect(stray).toBe(0)

        enabled_effects.switch(held, false)
        run(3)
      end)
    end)

    test("with nothing to run, claims once and not again each tick until a row is edited", function()
      staged(function()
        const part, held = animated()
        const claim = standing.claim
        local claims = 0

        standing.claim = function(...)
          const up = claim(...)

          if up ~= nil then
            claims += 1
          end

          return up
        end

        -- a property with no lanes, written through the cache it sits in
        part.Reflectance = 0
        attr.set(held, "Property", "Reflectance")

        const ok, err = pcall(function()
          enabled_effects.switch(held, true)
          run(2)
          expect(claims).toBe(1)

          -- the edit is taken up at the next tick
          edit(held, "Property", "Transparency")
          run(0.6)
          expect(claims).toBe(2)
          expect(part.Transparency > REST).toBe(true)

          -- and one left idle goes with its loop
          edit(held, "Property", "Reflectance")
          run(0.6)
          expect(claims).toBe(3)
          expectNear("back at rest", part.Transparency, REST)

          enabled_effects.switch(held, false)
          run(1)
          expect(next(animatorPlay.standing.tokens)).toBe(nil)
          expect(next(animatorPlay.standing.instances)).toBe(nil)
          expect(#(watching[held] or {})).toBe(0)
        end)

        standing.claim = claim

        if not ok then
          error(err, 0)
        end
      end)
    end)

    test("switched off while an edited run waits out its delay, lets the run it replaces play out", function()
      staged(function()
        const part, held = animated({ EmitDelay = 0.3 })

        -- a cycle of two seconds, so the switch off lands mid cycle
        const row = mods.attrName("property", "Transparency")

        lanes(held, "Transparency", { start = { tween(0, 1, 2) }, ["end"] = { tween(nil, 0.5, 0.5) } })
        attr.set(held, row, held:GetAttribute(row))

        enabled_effects.switch(held, true)
        run(1)
        expect(part.Transparency > REST).toBe(true)

        -- a tick takes the edit up and waits out its delay, and the loop is
        -- switched off meanwhile
        lanes(held, "Transparency", { start = { tween(nil, 1, 2) }, ["end"] = { tween(nil, 0.5, 0.5) } })
        edit(held, row, held:GetAttribute(row))
        run(0.3)
        enabled_effects.switch(held, false)

        -- past the delay the old run still climbs to the end of its cycle
        const was = part.Transparency

        run(0.4)
        expect(part.Transparency > was).toBe(true)

        run(3)
        expectNear("rest", part.Transparency, REST)
      end)
    end)

    test("overlapping Duration emits leave nothing in its book once all have ended", function()
      staged(function()
        const _, held = animated({ EmitDuration = 1 })

        for _ = 1, 5 do
          effects.emit(0, held)
          run(0.6)
        end

        run(5)
        expect(next(animatorPlay.standing.tokens)).toBe(nil)
        expect(next(animatorPlay.standing.instances)).toBe(nil)
      end)
    end)
  end)
end)
