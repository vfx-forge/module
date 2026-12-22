local clock = require("@mod/clock")
local mods = require("@mod/mods")
local value = require("@mod/value")
local codec = require("@mod/modifier_codec")
local frame = require("@mod/modifier_frame")
local harness = require("@tests/harness")
local fake_model = require("@tests/fake_model")
local effects = require("@srv/effects")
local registry = require("@mod/registry")
local scheduler = require("@mod/scheduler")
local retime = require("@mod/retime")
local controller = require("@vfx/controller")
local spin = require("@vfx/spin")
local test, expect = harness.test, harness.expect

frame.configure(harness.fakeEncoding, harness.fakeCompression)

-- each model's own share of its scale and its pivot, which the stand-in
-- ScaleTo and PivotTo keep
const SCALE = fake_model.scale
const PIVOT = fake_model.pivot

-- frames of 1/32 s, sampled every 0.25 s
const FRAME = 1 / 32
const EVERY = 8

-- how far the pre-change spin had turned, 0 to 1 of SpinRotation times
-- SpinDuration, every 0.25 s of real time, played under the frames above. it
-- has turned all the way from the first sample past each list on
const TURNED = {
  -- his: SpinDuration 2, SpinSpeed 1 ramping in over SpinSpeed_Duration 2
  ramped = {
    0.024316631,
    0.086081244,
    0.173866658,
    0.278029851,
    0.392244711,
    0.512447351,
    0.635915656,
    0.760737287,
    0.885737338,
  },
  -- an unauthored speed, 0 to 1 over the default 0.1 s
  plain = { 0.119262692, 0.244262686, 0.369262718, 0.494262655, 0.619262782, 0.744262719, 0.869262618, 0.994262821 },
  -- SpinSpeed 2 ramping in over 0.5 s
  fast = { 0.148935880, 0.391654051, 0.641654001, 0.891653951 },
  -- SpinDuration 1.5, ResetDelay 0.5, a stored speed lane 0.5 to 1.5 over 1 s
  laned = { 0.106770826, 0.255208330, 0.445312511, 0.677083331, 0.927083357 },
  -- SpinDuration and the speed left unset, ResetOnFinish on
  unset = { 0.477050616, 0.977050820 },
}

local function tween(a: number, b: number, opts: { [string]: any }?)
  const m: { [string]: any } = { kind = "tween", chain = false, start = value.lit(a), finish = value.lit(b) }

  for k, v in opts or {} do
    m[k] = v
  end

  return m
end

local function framed(lanes: { [string]: { any } }): string
  return frame.frame(codec.encode({ lanes = lanes }))
end

-- his Scale: up from nearly nothing over the spin, then a quarter of it back
-- down from wherever it stands
const SCALE_LANES = {
  start = { tween(0.001, 1, { seedable = true }) },
  ["end"] = { { kind = "tween", chain = true, finish = value.lit(0.001), share = 0.25 } },
}

-- the scale his lanes give at `t` seconds of the spin's own effect time
local function scaleAt(t: number): number
  if t <= 1.5 then
    return 0.001 + 0.999 * t / 2
  end

  const from = 0.001 + 0.999 * 0.75

  return from + (0.001 - from) * math.min((t - 1.5) / 0.5, 1)
end

local function model(attrs: { [string]: any }, mods: { [string]: { [string]: { any } } }?): Model
  registry.clear()
  registry.configure({ query = harness.query })
  harness.reset()
  effects.init({ setup = true } :: any)
  registry.register(spin)

  const m = harness.make("Model", harness.make("Folder")) :: Model
  harness.make("Part", m)

  m:SetAttribute("ResetOnFinish", false)

  for k, v in attrs do
    m:SetAttribute(k, v)
  end

  for name, lanes in mods or {} do
    m:AddTag("ForgeModifiers")
    m:SetAttribute(`ForgeAttrMods_{name}`, framed(lanes))
  end

  return m
end

type Sample = { t: number, scale: number, pivot: CFrame, running: boolean }

-- emits the model and samples it every 0.25 s for `seconds`
local function play(m: Model, seconds: number, before: ((env: any) -> ())?): { Sample }
  -- each play starts from the pose and scale the model was made with
  PIVOT[m] = nil
  SCALE[m] = nil

  const env = effects.emit(0, m)

  if before ~= nil then
    before(env)
  end

  const finished = env.Finished
  const out = {}

  for i = 1, math.round(seconds / FRAME) do
    scheduler.frame(FRAME)

    if i % EVERY == 0 then
      table.insert(out, {
        t = i * FRAME,
        scale = SCALE[m] or 1,
        pivot = PIVOT[m] or CFrame.new(),
        running = finished:getStatus() == "Started",
      })
    end
  end

  effects.deinit()

  return out
end

-- the yaws a randomizer drew below were recorded when every roll drew from a
-- fresh generator, which the harness starts alike, so each roll is handed one
-- again while `body` runs, in place of its effect's
local function alike(body: () -> ()): () -> ()
  return function()
    const roll = mods.roll

    mods.roll = function(queue: { any }, env: { [string]: any }?)
      return roll(queue, env, Random.new())
    end

    const ok, err = pcall(body)

    mods.roll = roll

    if not ok then
      error(err, 0)
    end
  end
end

local function near(a: number, b: number, what: string)
  assert(math.abs(a - b) < 1e-4, `{what}: expected {b}, got {a}`)
end

local function samePose(a: CFrame, b: CFrame, what: string)
  const x = { a:GetComponents() }
  const y = { b:GetComponents() }

  for i = 1, 12 do
    assert(math.abs(x[i] - y[i]) < 1e-4, `{what}: pose off by {math.abs(x[i] - y[i])} in component {i}`)
  end
end

-- the pose the pre-change spin left a model turning `rate` degrees a second
-- for `duration` at `turned` of the way
local function poseAt(rate: Vector3, duration: number, turned: number): CFrame
  const r = rate * duration * turned * math.pi / 180

  return CFrame.fromOrientation(r.X, r.Y, r.Z)
end

-- models saved as a rate, each with how far the pre-change spin had turned
-- every 0.25 s and where it stood once that list ran out
const RATED = {
  {
    turned = TURNED.ramped,
    attrs = {
      SpinDuration = 2,
      SpinRotation = Vector3.new(360, 360, 360),
      SpinSpeed = 1,
      SpinSpeed_Duration = 2,
    },
  },
  { turned = TURNED.plain, attrs = { SpinDuration = 2, SpinRotation = Vector3.new(0, 45, 0) } },
  {
    turned = TURNED.fast,
    attrs = {
      SpinDuration = 2,
      SpinRotation = Vector3.new(20, 45, -10),
      SpinSpeed = 2,
      SpinSpeed_Duration = 0.5,
    },
  },
  {
    turned = TURNED.laned,
    attrs = { SpinDuration = 1.5, ResetDelay = 0.5, SpinRotation = Vector3.new(0, 60, 0) },
    mods = { SpinSpeed = { start = { tween(0.5, 1.5, { duration = 1 }) } } },
  },
  -- no duration stored, so the default half second, and put back at the end
  { turned = TURNED.unset, rest = 0, attrs = { ResetOnFinish = true, SpinRotation = Vector3.new(0, 180, 0) } },
}

local function poseOf(setup: any, i: number): CFrame
  const turned = setup.turned[i] or setup.rest or 1

  return poseAt(setup.attrs.SpinRotation, setup.attrs.SpinDuration or 0.5, turned)
end

harness.suite(function()
  harness.describe("a spin model's clocks", function()
    test("its Scale runs SpinDuration of real time while a ramping Speed stretches only the rotation", function()
      const m = model({
        SpinDuration = 2,
        SpinRotation = Vector3.new(0, 45, 0),
        SpinSpeed = 1,
        SpinSpeed_Duration = 2,
      }, { Scale = SCALE_LANES })

      for _, s in play(m, 4) do
        near(s.scale, scaleAt(s.t), `scale at {s.t} s`)
      end
    end)

    test("its Scale is finished at exactly SpinDuration, and not a frame before", function()
      const m = model({
        SpinDuration = 2,
        SpinRotation = Vector3.new(0, 45, 0),
        SpinSpeed = 1,
        SpinSpeed_Duration = 2,
      }, { Scale = SCALE_LANES })

      const env = effects.emit(0, m)

      for _ = 1, 63 do
        scheduler.frame(FRAME)
      end

      assert(SCALE[m] > 0.01, `the scale was done before 2 s, at {SCALE[m]}`)

      scheduler.frame(FRAME)
      near(SCALE[m], 0.001, "scale at 2 s")

      -- the rotation, stretched by the ramp, still holds the emit open
      expect(env.Finished:getStatus()).toBe("Started")

      effects.deinit()
    end)

    test(
      "its Scale moves the model on every frame it moves, leaves it alone while it holds and lands on its end",
      function()
        -- a rise of a thousandth over half a second, held, then the end lane's
        -- fall over the last half second
        const m = model({ SpinDuration = 2 }, {
          Scale = {
            start = { tween(1, 1.001, { duration = 0.5 }) },
            ["end"] = { { kind = "tween", chain = true, finish = value.lit(1), share = 0.25 } },
          },
        })

        SCALE[m] = nil

        effects.emit(0, m)

        local last = SCALE[m]
        local moved = 0

        for _ = 1, 15 do
          scheduler.frame(FRAME)

          if SCALE[m] ~= last then
            moved += 1
            last = SCALE[m]
          end
        end

        expect(moved).toBe(15)

        for _ = 1, 3 do
          scheduler.frame(FRAME)
        end

        -- a scale set from outside, which stands only while the spin writes none
        SCALE[m] = 2

        local kept = 0

        for _ = 1, 28 do
          scheduler.frame(FRAME)

          if SCALE[m] == 2 then
            kept += 1
          end
        end

        expect(kept).toBe(28)

        for _ = 1, 34 do
          scheduler.frame(FRAME)
        end

        near(SCALE[m], 1, "the scale it ends at")
        effects.deinit()
      end
    )

    test("a speed from outside still slows or hurries its Scale: half speed ends it at 4 s, double at 1 s", function()
      for _, case in { { speed = 0.5, ends = 4 }, { speed = 2, ends = 1 } } do
        const m = model({
          SpinDuration = 2,
          SpinRotation = Vector3.new(0, 45, 0),
          SpinSpeed = 1,
          SpinSpeed_Duration = 2,
        }, { Scale = SCALE_LANES })

        const samples = play(m, 5, function(env: any)
          if case.speed < 1 then
            env:SetSpeed(case.speed)
          else
            clock.setGlobalSpeed(case.speed)
          end
        end)

        for _, s in samples do
          near(s.scale, scaleAt(s.t * case.speed), `scale at {s.t} s under {case.speed}x`)

          if s.t < case.ends then
            assert(s.scale > 0.01, `under {case.speed}x the scale was done at {s.t} s`)
          end
        end
      end
    end)

    test("a model saved as a rate turns as it did before Turn was a row", function()
      for n, setup in RATED do
        const m = model(setup.attrs, setup.mods)

        for i, s in play(m, 4, nil) do
          samePose(s.pivot, poseOf(setup, i), `setup {n} at {s.t} s`)
        end
      end
    end)

    test("converting a model saved as a rate writes its turn and plays the same pose at every sampled time", function()
      for n, setup in RATED do
        const m = model(setup.attrs, setup.mods)
        const sets, removes = spin.upgrade(m)

        assert(sets ~= nil and removes ~= nil, `setup {n} was not converted`)

        const turn = setup.attrs.SpinRotation * (setup.attrs.SpinDuration or 0.5)

        -- component by component, since a pose cannot tell a turn from one a
        -- whole turn longer
        near(sets.SpinTurn.X, turn.X, `setup {n}'s turn in X`)
        near(sets.SpinTurn.Y, turn.Y, `setup {n}'s turn in Y`)
        near(sets.SpinTurn.Z, turn.Z, `setup {n}'s turn in Z`)

        for key, v in sets do
          m:SetAttribute(key, v)
        end

        for _, key in removes do
          m:SetAttribute(key, nil)
        end

        expect(m:GetAttribute("SpinRotation")).toBe(nil)
        expect(spin.upgrade(m)).toBe(nil)

        for i, s in play(m, 4, nil) do
          samePose(s.pivot, poseOf(setup, i), `converted setup {n} at {s.t} s`)
        end
      end
    end)

    test("its Turn is how far it turns in all: a new duration or a retime changes the pace, never how far", function()
      for _, duration in { 1, 2, 3 } do
        const m = model({ SpinDuration = duration, SpinTurn = Vector3.new(0, 90, 0), SpinSpeed_Duration = 0 })

        -- at a constant Speed of 1 the turn is linear in time
        const function check(over: number, what: string)
          for _, s in play(m, 4, nil) do
            samePose(s.pivot, CFrame.fromOrientation(0, math.rad(90 * math.min(s.t / over, 1)), 0), `{what} at {s.t} s`)
          end
        end

        check(duration, `the turn over {duration} s`)

        retime.apply(m, 2, 0.5)
        effects.init({ setup = true } :: any)
        check(duration / 2, `the turn over {duration} s retimed twice as fast`)
      end
    end)

    test("a controller's TimeScale reaches the scale and the rotation alike", function()
      for _, case in { { scale = 0.5, ends = 4 }, { scale = 2, ends = 1 } } do
        const m = model({
          SpinDuration = 2,
          SpinTurn = Vector3.new(0, 90, 0),
          SpinSpeed_Duration = 0,
        }, { Scale = SCALE_LANES })

        registry.register(controller)

        const rule = harness.make("RayValue", m.Parent)
        rule:AddTag("Controller")
        rule:SetAttribute("Scope", "ParentAndDescendants")
        rule:SetAttribute("TimeScale", case.scale)
        rule:SetAttribute("EmitDuration", 10)

        const env = effects.emit(0, m, rule)
        const what = `under a TimeScale of {case.scale}`

        for i = 1, math.round(5 / FRAME) do
          scheduler.frame(FRAME)

          const t = i * FRAME
          const spun = t * case.scale

          if i % EVERY == 0 then
            near(SCALE[m], scaleAt(spun), `{what}, the scale at {t} s`)
            samePose(
              PIVOT[m],
              CFrame.fromOrientation(0, math.rad(45 * math.min(spun, 2)), 0),
              `{what}, the pose at {t} s`
            )
          end

          -- the scale's last frame before the end is short of it
          if math.abs(t - (case.ends - FRAME)) < 1e-9 then
            assert(SCALE[m] > 0.01, `{what} the scale was done at {t} s`)
          end
        end

        env:Clear()
        effects.deinit()
      end
    end)
  end)

  harness.describe("a spin model's turn and its rate", function()
    test("a rate stored beside a turn is what plays, and converting folds it into the turn", function()
      const m = model({
        SpinTurn = Vector3.new(0, 90, 0),
        SpinRotation = Vector3.new(0, 10, 0),
        SpinDuration = 2,
        SpinSpeed_Duration = 0,
      })

      const function check(samples: { Sample }, what: string)
        for _, s in samples do
          samePose(s.pivot, CFrame.fromOrientation(0, math.rad(10 * math.min(s.t, 2)), 0), `{what} at {s.t} s`)
        end
      end

      check(play(m, 3, nil), "the rate beside a turn")

      const sets, removes = spin.upgrade(m)

      assert(sets ~= nil and removes ~= nil, "the rate was not folded in")
      near(sets.SpinTurn.Y, 20, "the folded turn")

      for key, v in sets do
        m:SetAttribute(key, v)
      end

      for _, key in removes do
        m:SetAttribute(key, nil)
      end

      expect(spin.upgrade(m)).toBe(nil)

      effects.init({ setup = true } :: any)
      check(play(m, 3, nil), "the folded turn")
    end)

    test(
      "a randomizer in a folder under the model, or one an ObjectValue aims at it, drives the rate as a child does",
      alike(function()
        -- the pre-change spin's yaw every 0.25 s on two emits: the folder's draw
        -- lands after the first emit read its rate, the aimed one's before
        const STORED = { 2.3853, 4.8853, 7.3853, 9.8853, 10 }
        const RANDOMIZED = { 17.0717, 34.9647, 52.8576, 70.7506, 71.5719 }

        for _, form in
          {
            { name = "folder", yaw = { STORED, RANDOMIZED } },
            { name = "ObjectValue", yaw = { RANDOMIZED, RANDOMIZED } },
          }
        do
          const m = model({ SpinRotation = Vector3.new(0, 10, 0), SpinDuration = 1 })
          const root = m.Parent :: Instance
          const child = harness.make("RayValue", if form.name == "folder" then harness.make("Folder", m) else root)

          if form.name == "ObjectValue" then
            const aim = harness.make("ObjectValue", child) :: ObjectValue
            aim.Value = m
          end

          child.Name = "SpinRotation"
          child:AddTag("AttributeRandomizer")
          child:SetAttribute("_START_VALUE", Vector3.new())
          child:SetAttribute("_END_VALUE", Vector3.new(0, 170, 0))

          expect(spin.upgrade(m)).toBe(nil)

          for emit = 1, 2 do
            PIVOT[m] = nil
            effects.emit(0, if form.name == "folder" then m else root)

            for i = 1, math.round(3 / FRAME) do
              scheduler.frame(FRAME)

              if i % EVERY == 0 then
                const turned = form.yaw[emit]
                const yaw = turned[i // EVERY] or turned[#turned]

                samePose(
                  PIVOT[m],
                  CFrame.fromOrientation(0, math.rad(yaw), 0),
                  `{form.name}, emit {emit} at {i * FRAME} s`
                )
              end
            end

            -- the draw left on the rate is still a driven rate, never folded
            expect(spin.upgrade(m)).toBe(nil)
          end

          effects.deinit()
        end
      end)
    )

    test(
      "a turn stored beside a driven rate and no rate plays the rate from the first emit, and the card shows Rotation",
      alike(function()
        const RANDOMIZED = { 17.0717, 34.9647, 52.8576, 70.7506, 71.5719 }
        const STILL = { 0 }

        -- the rate an emit reads: the child's draw lands before it, the folder's
        -- after it, and a lane is not read at all, so with no rate stored the
        -- folder's first emit and every laned one turn by Rotation's zero
        const CASES = {
          { name = "a randomizer child", holder = "model", yaw = { RANDOMIZED, RANDOMIZED } },
          { name = "a randomizer in a folder", holder = "folder", yaw = { STILL, RANDOMIZED } },
          {
            name = "a rate lane",
            mods = {
              SpinRotation = {
                start = {
                  tween(0, 1, { start = value.lit(Vector3.new()), finish = value.lit(Vector3.new(0, 400, 0)) }),
                },
              },
            },
            yaw = { STILL, STILL },
          },
        }

        for _, case in CASES do
          const m = model({ SpinTurn = Vector3.new(0, 10, 0), SpinDuration = 1 }, case.mods)

          if case.holder ~= nil then
            const child = harness.make("RayValue", if case.holder == "folder" then harness.make("Folder", m) else m)
            child.Name = "SpinRotation"
            child:AddTag("AttributeRandomizer")
            child:SetAttribute("_START_VALUE", Vector3.new())
            child:SetAttribute("_END_VALUE", Vector3.new(0, 170, 0))
          end

          const ctx = { ref = m, obj = m, effect = spin }

          expect(spin.attributes.SpinTurn.hiddenRule(ctx, {}, {})).toBe(true)
          expect(spin.attributes.SpinRotation.hiddenRule(ctx, {}, {})).toBe(false)

          for emit = 1, 2 do
            PIVOT[m] = nil
            effects.emit(0, m)

            for i = 1, math.round(3 / FRAME) do
              scheduler.frame(FRAME)

              if i % EVERY == 0 then
                const turned = case.yaw[emit]
                const yaw = turned[i // EVERY] or turned[#turned]

                samePose(
                  PIVOT[m] or CFrame.new(),
                  CFrame.fromOrientation(0, math.rad(yaw), 0),
                  `{case.name}, emit {emit} at {i * FRAME} s`
                )
              end
            end
          end

          effects.deinit()
        end
      end)
    )

    test(
      "a rate something drives stays a rate: converting leaves it, and every emit turns as it did before",
      alike(function()
        -- the pre-change spin's yaw every 0.25 s, the same on both emits
        const RANDOMIZED = { 17.0717, 34.9647, 52.8576, 70.7506, 71.5719 }
        const LANED = { 21.4673, 43.9673, 66.4673, 88.9673, 90 }

        const rate =
          { start = { tween(0, 1, { start = value.lit(Vector3.new()), finish = value.lit(Vector3.new(0, 400, 0)) }) } }
        const CASES = {
          {
            name = "a v2 randomizer child",
            yaw = RANDOMIZED,
            child = true,
            attrs = { SpinRotation = Vector3.new(0, 10, 0) },
          },
          { name = "a rate lane", yaw = LANED, mods = { SpinRotation = rate } },
          {
            name = "a rate lane and a duration lane",
            yaw = LANED,
            mods = { SpinRotation = rate, SpinDuration = { start = { tween(1, 3) } } },
          },
        }

        for _, case in CASES do
          const m = model(
            { SpinRotation = (case.attrs or {}).SpinRotation or Vector3.new(0, 90, 0), SpinDuration = 1 },
            case.mods
          )

          if case.child then
            const child = harness.make("RayValue", m)
            child.Name = "SpinRotation"
            child:AddTag("AttributeRandomizer")
            child:SetAttribute("_START_VALUE", Vector3.new())
            child:SetAttribute("_END_VALUE", Vector3.new(0, 170, 0))
          end

          const sets, removes = spin.upgrade(m)

          expect(sets).toBe(nil)
          expect(removes).toBe(nil)

          for emit = 1, 2 do
            effects.init({ setup = true } :: any)

            for i, s in play(m, 3, nil) do
              const yaw = case.yaw[i] or case.yaw[#case.yaw]

              samePose(s.pivot, CFrame.fromOrientation(0, math.rad(yaw), 0), `{case.name}, emit {emit} at {s.t} s`)
            end
          end
        end
      end)
    )
  end)

  harness.describe("a spin model's end", function()
    test("SyncPosition follows the parent for the whole emit, after a fast rotation has ended too", function()
      const m = model({
        SpinTurn = Vector3.new(0, 90, 0),
        SpinDuration = 2,
        SpinSpeed = 2,
        SpinSpeed_Duration = 0,
        SyncPosition = true,
      }, { Scale = { start = { tween(1, 0.2) } } })

      const part = harness.make("Part", m.Parent) :: Part
      part.Anchored = true
      m.Parent = part

      const env = effects.emit(0, m)
      local followed = 0

      for i = 1, 64 do
        part.CFrame = CFrame.new(i * FRAME * 10, 0, 0)
        scheduler.frame(FRAME)

        if env.Finished:getStatus() ~= "Started" then
          break
        end

        near(PIVOT[m].X, part.CFrame.X, `the model's X at {i * FRAME} s`)
        followed = i
      end

      -- the rotation ended at 1 s; the scale holds the emit to 2 s
      assert(followed * FRAME >= 1.96875, `followed only to {followed * FRAME} s`)

      effects.deinit()
    end)

    test(
      "the emit ends, and ResetOnFinish puts the model back, once both the scale and the rotation have ended",
      function()
        for _, case in
          {
            { speed = 0.5, delay = 0, ends = 4 },
            { speed = 0.5, delay = 0.5, ends = 5 },
            { speed = 1, delay = 0, ends = 2 },
            { speed = 1, delay = 0.5, ends = 2.5 },
            { speed = 2, delay = 0, ends = 2 },
            { speed = 2, delay = 0.5, ends = 2 },
          }
        do
          const m = model({
            SpinTurn = Vector3.new(0, 90, 0),
            SpinDuration = 2,
            SpinSpeed = case.speed,
            SpinSpeed_Duration = 0,
            ResetDelay = case.delay,
            ResetOnFinish = true,
          }, { Scale = { start = { tween(1, 0.2) } } })

          const env = effects.emit(0, m)
          const what = `Speed {case.speed}, ResetDelay {case.delay}`
          local endedAt: number? = nil

          for i = 1, math.round(6 / FRAME) do
            scheduler.frame(FRAME)

            if env.Finished:getStatus() ~= "Started" then
              endedAt = i * FRAME
              break
            end

            -- held at the end pose, never put back early
            assert(SCALE[m] < 1, `{what}: the scale was put back at {i * FRAME} s`)
          end

          expect(endedAt).toBe(case.ends)
          near(SCALE[m], 1, `{what}: the scale put back`)
          samePose(PIVOT[m], CFrame.new(), `{what}: the pose put back`)

          effects.deinit()
        end
      end
    )

    test("a model with a trail stands at its start for a frame, then turns evenly to its end on time", function()
      const m = model({ SpinTurn = Vector3.new(0, 90, 0), SpinDuration = 5 * FRAME, SpinSpeed_Duration = 0 })

      harness.make("Trail", m:FindFirstChildOfClass("Part") :: Part)
      effects.emit(0, m)

      for _, share in { 0, 0.25, 0.5, 0.75, 1 } do
        scheduler.frame(FRAME)
        samePose(PIVOT[m], CFrame.fromOrientation(0, math.rad(90 * share), 0), `{share} of the turn`)
      end

      effects.deinit()
    end)

    test("a model with a trail stands at the end of its turn for a frame, which drops no emit", function()
      const ENDS = 8

      const function spun(trailing: boolean): Model
        const m = model({
          SpinTurn = Vector3.new(0, 90, 0),
          SpinDuration = ENDS * FRAME,
          SpinSpeed_Duration = 0,
          ResetOnFinish = true,
        })

        if trailing then
          harness.make("Trail", m:FindFirstChildOfClass("Part") :: Part)
        end

        return m
      end

      const function run(m: Model): any
        const env = effects.emit(0, m)

        for _ = 1, ENDS do
          scheduler.frame(FRAME)
        end

        return env
      end

      const REST, TURNED_WHOLE = CFrame.new(), CFrame.fromOrientation(0, math.rad(90), 0)

      const plain = spun(false)

      expect(run(plain).Finished:getStatus()).toBe("Resolved")
      samePose(PIVOT[plain], REST, "no trail, put back as the turn ends")
      effects.deinit()

      const m = spun(true)
      const first = run(m)

      samePose(PIVOT[m], TURNED_WHOLE, "the end of the turn, as it renders")

      -- a second emit in the same frame plays, from the pose the model rests at
      const second = run(m)

      expect(first.Finished:getStatus()).toBe("Resolved")
      samePose(PIVOT[m], TURNED_WHOLE, "the second turn's end")
      scheduler.frame(FRAME)
      samePose(PIVOT[m], REST, "put back a frame later")
      expect(second.Finished:getStatus()).toBe("Resolved")

      effects.deinit()
    end)

    test("an emit while the last one still holds the model is dropped, and one after it ends plays", function()
      const ATTRS = {
        SpinTurn = Vector3.new(0, 90, 0),
        SpinDuration = 2,
        SpinSpeed = 2,
        SpinSpeed_Duration = 0,
        ResetDelay = 0.5,
        ResetOnFinish = true,
      }
      const LANES = { Scale = { start = { tween(1, 0.2) } } }

      -- each frame's pose and scale over three seconds, emitting again after
      -- frame `again`, and whether that second emit was still running at the end
      const function run(again: number?): ({ { pivot: CFrame, scale: number } }, boolean)
        const m = model(ATTRS, LANES)
        const out = {}
        local second = nil

        effects.emit(0, m)

        for i = 1, math.round(3 / FRAME) do
          scheduler.frame(FRAME)
          table.insert(out, { pivot = PIVOT[m] or CFrame.new(), scale = SCALE[m] or 1 })

          if i == again then
            second = effects.emit(0, m)
          end
        end

        const running = second ~= nil and second.Finished:getStatus() == "Started"

        effects.deinit()

        return out, running
      end

      const solo = run(nil)
      const ENDS = math.round(2 / FRAME)

      -- at 1.5 s the first still holds the model until its scale ends at 2.0 s
      const held, dropped = run(math.round(1.5 / FRAME))

      expect(dropped).toBe(false)

      for i, s in held do
        samePose(s.pivot, solo[i].pivot, `dropped emit, frame {i}`)
        near(s.scale, solo[i].scale, `dropped emit, scale at frame {i}`)
      end

      -- at 2.0 s the first has ended and put the model back, so the second
      -- plays from the start, frame for frame as the first did
      const replayed, played = run(ENDS)

      expect(played).toBe(true)

      for i = ENDS + 1, #replayed do
        samePose(replayed[i].pivot, solo[i - ENDS].pivot, `second emit, frame {i}`)
        near(replayed[i].scale, solo[i - ENDS].scale, `second emit, scale at frame {i}`)
      end
    end)
  end)

  harness.describe("a beam in a spin model", function()
    -- a ring piece: a beam bent between two attachments of the model's part,
    -- in a model whose Scale grows from 1 to 3 over its one second spin,
    -- answering the copy the beam played on and the frames it drew
    local function grown(lengthScale: number?, opts: { nested: boolean?, delay: number? }?)
      const m = model({ SpinDuration = 1 }, { Scale = { start = { tween(1, 3) } } })
      local part = m:FindFirstChildOfClass("Part") :: Part

      -- the ring a model deeper: its part in a model of its own, which the
      -- spin's model holds
      if opts ~= nil and opts.nested then
        part = harness.make("Part", harness.make("Model", m)) :: Part
      end

      const beam = harness.make("Beam", part) :: Beam
      const a0 = harness.make("Attachment", part) :: Attachment
      const a1 = harness.make("Attachment", part) :: Attachment

      a0.CFrame = CFrame.new(-4, 0, 0)
      a1.CFrame = CFrame.new(4, 0, 0)

      beam.Attachment0 = a0
      beam.Attachment1 = a1
      beam.CurveSize0 = 2
      beam.CurveSize1 = -2
      beam.Width0 = 1
      beam.Width1 = 0.5
      beam:SetAttribute("EffectDuration", NumberRange.new(2, 2))

      if lengthScale ~= nil then
        beam:SetAttribute("LengthScale", lengthScale)
      end

      if opts ~= nil and opts.delay ~= nil then
        beam:SetAttribute("EmitDelay", opts.delay)
      end

      const beam_effect = require("@vfx/beam")
      const watched = table.clone(beam_effect) :: any
      local seen: any = nil

      watched.emit = function(ctx: any, attrs: any, props: any)
        seen = ctx

        return (beam_effect :: any).emit(ctx, attrs, props)
      end

      registry.register(watched)
      SCALE[m] = nil

      const env = effects.emit(0, m)

      -- past the spin, the model holding at 3 while the beam still shows
      for _ = 1, math.round(1.5 / FRAME) do
        scheduler.frame(FRAME)
      end

      assert(seen ~= nil and seen.obj ~= beam, "the beam played on no copy")

      const copy = seen.obj :: Beam
      const out = {
        scale = SCALE[m],
        curve0 = copy.CurveSize0,
        curve1 = copy.CurveSize1,
        width0 = copy.Width0,
        width1 = copy.Width1,
        a0 = copy.Attachment0 and copy.Attachment0.CFrame.Position,
        a1 = copy.Attachment1 and copy.Attachment1.CFrame.Position,
        thrown = copy.Attachment0 ~= a0,
      }

      env:Clear()
      effects.deinit()

      return out
    end

    -- the spin's first ScaleTo runs before the beam is read, so the beam read
    -- the model at 0.001 and grew a lane's width, which the engine never
    -- scaled, by the model's scale over that: a thousandfold by the end
    test("a lane's width grows with the model from its rest, a Scale rising from 0.001 too", function()
      const m = model({ SpinDuration = 2 }, { Scale = { start = { tween(0.001, 1.64) } } })
      const part = m:FindFirstChildOfClass("Part") :: Part
      const beam = harness.make("Beam", part) :: Beam
      const a0 = harness.make("Attachment", part) :: Attachment
      const a1 = harness.make("Attachment", part) :: Attachment

      a0.CFrame = CFrame.new(-4, 0, 0)
      a1.CFrame = CFrame.new(4, 0, 0)

      beam.Attachment0 = a0
      beam.Attachment1 = a1
      beam.Width0 = 3
      beam.Width1 = 0.5
      beam.CurveSize0 = 2
      beam:SetAttribute("EffectDuration", NumberRange.new(3, 3))
      beam:AddTag("ForgeModifiers")
      beam:SetAttribute("ForgePropMods_Width0", framed({ start = { tween(0.5, 1, { duration = 1 }) } }))

      const beam_effect = require("@vfx/beam")
      const watched = table.clone(beam_effect) :: any
      local seen: any = nil

      watched.emit = function(ctx: any, attrs: any, props: any)
        seen = ctx

        return (beam_effect :: any).emit(ctx, attrs, props)
      end

      registry.register(watched)
      SCALE[m] = nil

      const env = effects.emit(0, m)
      const drawn = {}

      for i = 1, math.round(2.5 / FRAME) do
        scheduler.frame(FRAME)

        if i == 32 or i == math.round(2.5 / FRAME) then
          const copy = seen.obj :: Beam

          table.insert(
            drawn,
            { scale = SCALE[m], width0 = copy.Width0, width1 = copy.Width1, curve0 = copy.CurveSize0 }
          )
        end
      end

      env:Clear()
      effects.deinit()

      -- halfway up, the lane at its end
      near(drawn[1].width0, drawn[1].scale, "Width0 halfway")
      near(drawn[1].width1, 0.5 * drawn[1].scale, "Width1 halfway")

      near(drawn[2].scale, 1.64, "the model's scale")
      near(drawn[2].width0, 1.64, "Width0")
      near(drawn[2].width1, 0.82, "Width1")
      near(drawn[2].curve0, 3.28, "CurveSize0")
    end)

    test("its copy keeps its curves and widths in step with the model's scale", function()
      const drawn = grown()

      near(drawn.scale, 3, "the model's scale")
      near(drawn.curve0, 6, "CurveSize0")
      near(drawn.curve1, -6, "CurveSize1")
      near(drawn.width0, 3, "Width0")
      near(drawn.width1, 1.5, "Width1")
    end)

    test("a ring a model deeper follows the spin's model, whose scale its own counts", function()
      const drawn = grown(nil, { nested = true })

      near(drawn.curve0, 6, "CurveSize0")
      near(drawn.width1, 1.5, "Width1")
    end)

    -- the model grows during the delay, and the throwaways with it, before
    -- the beam reads where they stand: that growth is counted once
    test("a stretched copy emitted after a delay grows its throwaways once", function()
      const drawn = grown(0.5, { delay = 0.5 })

      near(drawn.curve0, 6, "CurveSize0")
      near(drawn.a0.X, -6, "Attachment0's offset")
      near(drawn.a1.X, 6, "Attachment1's offset")
    end)

    test("a stretched copy's throwaways stand where the grown model puts its ends", function()
      const drawn = grown(0.5)

      expect(drawn.thrown).toBe(true)
      near(drawn.curve0, 6, "CurveSize0")
      near(drawn.a0.X, -6, "Attachment0's offset")
      near(drawn.a1.X, 6, "Attachment1's offset")
    end)
  end)
end)
