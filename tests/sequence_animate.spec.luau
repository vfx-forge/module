const harness = require("@tests/harness")
const scheduler = require("@mod/scheduler")
const player = require("@mod/sequence/player")

const describe, test, expect = harness.describe, harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

-- a stand-in AnimationTrack counting what the player does to it; its fade is
-- over at once, so Ended fires as it is connected
type Fake = {
  TimePosition: number,
  IsPlaying: boolean,
  Speed: number,
  Length: number,
  Looped: boolean,
  plays: number,
  stops: number,
  speeds: { number },
  destroyed: number,
  animationDestroyed: number,
}

type Call = { model: Model, id: number, track: Fake? }

type Options = {
  -- no load seam: the module's own load runs
  real: boolean?,
  owner: string?,
  -- each model's owner, over `owner`
  owners: { [Model]: string }?,
  replicated: Fake?,
  -- the animation's own Loop flag, as its KeyframeSequence was saved
  looped: boolean?,
  -- ids the game may not use: their tracks never get a Length
  refused: { [number]: boolean }?,
}

const function fake(): Fake
  const track: any = {
    TimePosition = 0,
    IsPlaying = false,
    Speed = 1,
    Length = 2,
    Looped = false,
    plays = 0,
    stops = 0,
    speeds = {},
    destroyed = 0,
    animationDestroyed = 0,
  }

  track.Animation = {
    Destroy = function()
      track.animationDestroyed += 1
    end,
  }

  track.Ended = {
    Once = function(_, callback: () -> ())
      callback()
    end,
  }

  function track.Play(self: any)
    self.plays += 1
    self.IsPlaying = true
  end

  function track.Stop(self: any)
    self.stops += 1
    self.IsPlaying = false
  end

  function track.AdjustSpeed(self: any, speed: number)
    table.insert(self.speeds, speed)
    self.Speed = speed
  end

  function track.Destroy(self: any)
    self.destroyed += 1
  end

  return track
end

-- a host whose load writes down each call and answers a fake track, whose
-- ownerOf answers `owner`, and whose find writes down each call and answers
-- `replicated`
const function hostOf(given: Options?): (any, { Call }, { Call })
  const opts: Options = given or {}
  const loads: { Call } = {}
  const finds: { Call } = {}

  const function load(model: Model, id: number): any
    const track = fake()

    if opts.refused and opts.refused[id] then
      track.Length = 0
    end

    track.Looped = opts.looped == true

    table.insert(loads, { model = model, id = id, track = track })

    return track
  end

  const host = {
    setup = true,
    emit = function() end,
    enable = function() end,
    disable = function() end,
    load = if opts.real then nil else load,
    ownerOf = function(model: Model)
      return if opts.owners and opts.owners[model] then opts.owners[model] else opts.owner
    end,
    find = function(model: Model, id: number): any
      table.insert(finds, { model = model, id = id, track = opts.replicated })

      return opts.replicated
    end,
  }

  return host, loads, finds
end

const function row(parent: Instance?, class: string, name: string, attrs: { [string]: any }): Instance
  const inst = harness.make(class, parent)

  inst.Name = name

  for field, value in attrs do
    inst:SetAttribute(field, value)
  end

  return inst
end

-- rig groups in card order, each { name, attrs }, and a World event at frame 30
const function exported(rigs: { { any } }): Instance
  const root = row(nil, "Folder", "Root", {})
  const sequence = row(root, "Folder", "Seq", { version = 1, fps = 60, length = 90, runtime = "3.3.0" })

  for i, entry in rigs do
    const attrs = table.clone(entry[2] or {})

    attrs.kind = "rig"
    attrs.order = i
    attrs.rest = CFrame.new()
    row(sequence, "Folder", entry[1], attrs)
  end

  const world = row(sequence, "Folder", "World", { kind = "world", order = #rigs + 1 })

  row(world, "Folder", "Hit", { kind = "event", order = 1, frame = 30 })

  return root
end

-- each time the play reaches Hit
const function hits(handle: player.Handle): { boolean }
  const fired = {}

  handle:GetEventSignal("Hit"):Connect(function()
    table.insert(fired, true)
  end)

  return fired
end

const function frames(count: number)
  scheduler.start()

  for _ = 1, count do
    harness.render(1 / 60)
  end

  scheduler.stop()
end

-- notk loads 123 and drives, R6 loads 456 and starts at `start`
const function pair(start: number): (player.Handle, Fake, Fake)
  const host, loads = hostOf()
  const handle = player
    .new(exported({ { "notk", { animation_id = 123 } }, { "R6", { animation_id = 456, start = start } } }), host)
    :Play({
      origin = CFrame.new(),
      rigs = { notk = { model = harness.make("Model") }, R6 = { model = harness.make("Model") } },
    })

  return handle, loads[1].track :: Fake, loads[2].track :: Fake
end

harness.suite(function()
  describe("a sequence playing a rig's uploaded animation", function()
    test("a rig mapped without a track loads its animation_id, plays it, and its track drives the clock", function()
      const host, loads = hostOf()
      const model = harness.make("Model")
      const handle = player.new(exported({ { "notk", { animation_id = 123 } } }), host):Play({
        origin = CFrame.new(),
        rigs = { notk = { model = model } },
      })
      const fired = hits(handle)

      expect(#loads).toBe(1)
      expect(loads[1].model).toBe(model)
      expect(loads[1].id).toBe(123)

      const track = loads[1].track :: Fake

      expect(track.plays).toBe(1)

      -- far past the event, but not playing: the clock holds at the start
      track.IsPlaying = false
      track.TimePosition = 0.6
      frames(3)

      expect(#fired).toBe(0)

      track.IsPlaying = true
      track.TimePosition = 0.45
      frames(1)

      expect(#fired).toBe(0)

      track.TimePosition = 0.5
      frames(1)

      expect(#fired).toBe(1)
      handle:Clear()
    end)

    test("a given track, animate = false or no animation_id loads nothing", function()
      const host, loads = hostOf()
      const sequence = player.new(exported({ { "notk", { animation_id = 123 } }, { "R6", {} } }), host)
      const model = harness.make("Model")
      const given = harness.make("AnimationTrack")

      for _, rigs in
        {
          { notk = { model = model, track = given } },
          { notk = { model = model, animate = false } },
          { R6 = { model = model } },
        }
      do
        sequence:Play({ origin = CFrame.new(), rigs = rigs }):Clear()
      end

      expect(#loads).toBe(0)
    end)

    test("the first rig in card order with a track, given or loaded, drives the clock", function()
      const host, loads = hostOf()
      const handle = player.new(exported({ { "notk", {} }, { "R6", { animation_id = 456 } } }), host):Play({
        origin = CFrame.new(),
        rigs = { notk = { model = harness.make("Model") }, R6 = { model = harness.make("Model") } },
      })
      const fired = hits(handle)

      expect(#loads).toBe(1)
      expect(loads[1].id).toBe(456)

      const track = loads[1].track :: Fake

      track.TimePosition = 0.1
      frames(2)

      expect(#fired).toBe(0)

      -- on its own clock the sequence would be at frame 3
      track.TimePosition = 0.5
      frames(1)

      expect(#fired).toBe(1)
      handle:Clear()
    end)

    test("a second loaded rig starts its track at its start frame", function()
      const handle, driver, second = pair(12)

      expect(driver.plays).toBe(1)
      expect(second.plays).toBe(0)

      driver.TimePosition = 0.1
      frames(1)

      expect(second.plays).toBe(0)

      driver.TimePosition = 0.25
      frames(1)

      expect(second.plays).toBe(1)
      expect(math.abs(second.TimePosition - (15 - 12) / 60) < 1e-9).toBe(true)

      -- it keeps to the driver's speed
      driver.Speed = 2
      frames(1)

      expect(second.speeds[#second.speeds]).toBe(2)
      expect(second.plays).toBe(1)
      handle:Clear()
    end)

    test("a second loaded rig waits for the driver to be seen playing", function()
      const handle, driver, second = pair(0)

      -- as a game's track not played yet
      driver.IsPlaying = false
      frames(2)

      expect(second.plays).toBe(0)

      driver.IsPlaying = true
      frames(1)

      expect(second.plays).toBe(1)
      handle:Clear()
    end)

    test("a loaded track plays once, whatever its animation's Loop flag, so one Play emits once", function()
      const host, loads = hostOf({ looped = true })
      const handle = player.new(exported({ { "notk", { animation_id = 123 } } }), host):Play({
        origin = CFrame.new(),
        rigs = { notk = { model = harness.make("Model") } },
      })
      const fired = hits(handle)
      const track = loads[1].track :: Fake

      expect(track.Looped).toBe(false)

      -- the asset's own flag landing after the load
      track.Looped = true
      frames(1)

      expect(track.Looped).toBe(false)

      track.TimePosition = 0.5
      frames(1)
      track.TimePosition = 1.95
      frames(1)

      -- not looped, the engine stops it at its end
      track.IsPlaying = false
      track.TimePosition = 2
      frames(2)

      expect(#fired).toBe(1)
      expect(handle:IsPlaying()).toBe(false)
      expect(track.plays).toBe(1)
      expect(track.destroyed).toBe(1)
    end)

    test("a second loaded rig stops on a lap wrap of an adopted track and starts at its start frame again", function()
      const driver = fake()
      const mapped = harness.make("Model") :: Model

      driver.IsPlaying = true
      driver.Looped = true
      driver.Length = 1

      const host, loads = hostOf({ owners = { [mapped] = "other" }, replicated = driver })
      const handle = player
        .new(exported({ { "notk", { animation_id = 123 } }, { "R6", { animation_id = 456, start = 12 } } }), host)
        :Play({
          origin = CFrame.new(),
          rigs = { notk = { model = mapped }, R6 = { model = harness.make("Model") } },
        })
      const second = loads[1].track :: Fake

      driver.TimePosition = 0.5
      frames(1)

      expect(second.plays).toBe(1)

      -- the driver wraps to frame 6, before the second rig's start
      driver.TimePosition = 0.1
      frames(1)

      expect(second.stops).toBe(1)
      expect(second.plays).toBe(1)

      driver.TimePosition = 0.3
      frames(1)

      expect(second.plays).toBe(2)
      expect(math.abs(second.TimePosition - (18 - 12) / 60) < 1e-9).toBe(true)
      handle:Clear()
    end)

    test(
      "loaded tracks stop and go when the play ends, on Stop and on Clear, and a given track is left alone",
      function()
        const host, loads = hostOf()
        const sequence = player.new(
          exported({ { "notk", { animation_id = 123 } }, { "R6", { animation_id = 456 } }, { "Hero", {} } }),
          host
        )

        for _, ending in { "run out", "Stop", "Clear" } do
          table.clear(loads)

          -- a real AnimationTrack, which lune cannot stop: touching it throws
          const given = harness.make("AnimationTrack")

          local driver: Fake, second: Fake
          local handle: player.Handle

          const warnings = harness.captureWarnings(function()
            handle = sequence:Play({
              origin = CFrame.new(),
              rigs = {
                notk = { model = harness.make("Model") },
                R6 = { model = harness.make("Model") },
                Hero = { model = harness.make("Model"), track = given },
              },
            })
            driver, second = loads[1].track :: Fake, loads[2].track :: Fake
            driver.TimePosition = 0.1
            frames(1)

            expect(second.plays).toBe(1)

            if ending == "run out" then
              -- a track stopped early ends the play
              driver.IsPlaying = false
              frames(1)
            elseif ending == "Stop" then
              handle:Stop()
            else
              handle:Clear()
            end
          end)

          expect(#warnings).toBe(0)
          expect(handle:IsPlaying()).toBe(false)

          for _, track in { driver, second } do
            expect(track.stops).toBe(1)
            expect(track.destroyed).toBe(1)
            expect(track.animationDestroyed).toBe(1)
          end

          handle:Clear()
        end
      end
    )

    test("a model with no Animator warns once and the rig follows the sequence's own clock", function()
      const host = hostOf({ real = true })

      local handle: player.Handle
      local fired: { boolean } = {}

      const warnings = harness.captureWarnings(function()
        handle = player.new(exported({ { "notk", { animation_id = 123 } } }), host):Play({
          origin = CFrame.new(),
          rigs = { notk = { model = harness.make("Model") } },
        })
        fired = hits(handle)
        frames(29)

        expect(#fired).toBe(0)

        frames(1)
      end)

      expect(#fired).toBe(1)
      expect(#warnings).toBe(1)
      expect(string.find(warnings[1], "rigs.notk", 1, true) ~= nil).toBe(true)
      handle:Clear()
    end)

    test("another player's character is never loaded on: its playing track drives and is left alone", function()
      const replicated = fake()

      replicated.IsPlaying = true

      const host, loads, finds = hostOf({ owner = "other", replicated = replicated })
      const model = harness.make("Model")
      const handle = player.new(exported({ { "notk", { animation_id = 123 } } }), host):Play({
        origin = CFrame.new(),
        rigs = { notk = { model = model } },
      })
      const fired = hits(handle)

      expect(#loads).toBe(0)
      expect(#finds).toBe(1)
      expect(finds[1].model).toBe(model)
      expect(finds[1].id).toBe(123)
      expect(replicated.plays).toBe(0)

      replicated.TimePosition = 0.5
      frames(1)

      expect(#fired).toBe(1)
      handle:Clear()

      expect(replicated.stops).toBe(0)
      expect(replicated.destroyed).toBe(0)
    end)

    test("another player's character with no playing track follows the clock without a warning", function()
      const host, loads = hostOf({ owner = "other" })

      local fired: { boolean } = {}
      local handle: player.Handle

      const warnings = harness.captureWarnings(function()
        handle = player.new(exported({ { "notk", { animation_id = 123 } } }), host):Play({
          origin = CFrame.new(),
          rigs = { notk = { model = harness.make("Model") } },
        })
        fired = hits(handle)
        frames(30)
      end)

      expect(#loads).toBe(0)
      expect(#warnings).toBe(0)
      expect(#fired).toBe(1)
      handle:Clear()

      -- the local character loads as any other model does
      const localHost, localLoads = hostOf({ owner = "local" })

      player
        .new(exported({ { "notk", { animation_id = 123 } } }), localHost)
        :Play({ origin = CFrame.new(), rigs = { notk = { model = harness.make("Model") } } })
        :Clear()

      expect(#localLoads).toBe(1)
    end)

    test("a loaded driver that gets no Length in 3 s warns, goes, and the sequence runs on its own clock", function()
      const host, loads = hostOf({ refused = { [123] = true } })

      local handle: player.Handle
      local fired: { boolean } = {}

      const early = harness.captureWarnings(function()
        handle = player.new(exported({ { "notk", { animation_id = 123 } } }), host):Play({
          origin = CFrame.new(),
          rigs = { notk = { model = harness.make("Model") } },
        })
        fired = hits(handle)
        frames(170)
      end)

      const track = loads[1].track :: Fake

      -- held at the start, waiting for it
      expect(#early).toBe(0)
      expect(#fired).toBe(0)
      expect(track.stops).toBe(0)

      const late = harness.captureWarnings(function()
        frames(20)
      end)

      expect(#late).toBe(1)
      expect(string.find(late[1], "rig notk's animation 123 did not load in 3 s", 1, true) ~= nil).toBe(true)
      expect(track.stops).toBe(1)
      expect(track.destroyed).toBe(1)
      expect(track.animationDestroyed).toBe(1)
      expect(#fired).toBe(0)

      frames(40)

      expect(#fired).toBe(1)
      expect(handle:IsPlaying()).toBe(true)
      handle:Clear()

      expect(track.stops).toBe(1)
    end)

    test("a loaded second rig that gets no Length in 3 s warns and goes, and the driver plays on", function()
      const host, loads = hostOf({ refused = { [456] = true } })

      local handle: player.Handle

      const warnings = harness.captureWarnings(function()
        handle =
          player.new(exported({ { "notk", { animation_id = 123 } }, { "R6", { animation_id = 456 } } }), host):Play({
            origin = CFrame.new(),
            rigs = { notk = { model = harness.make("Model") }, R6 = { model = harness.make("Model") } },
          })
        frames(190)
      end)

      const driver, second = loads[1].track :: Fake, loads[2].track :: Fake

      expect(#warnings).toBe(1)
      expect(string.find(warnings[1], "rig R6's animation 456", 1, true) ~= nil).toBe(true)
      expect(second.stops).toBe(1)
      expect(second.destroyed).toBe(1)
      expect(driver.stops).toBe(0)

      -- gone from the play: a lap does not start it again
      driver.Looped = true
      driver.TimePosition = 0.5
      frames(1)
      driver.TimePosition = 0.1
      frames(1)

      expect(second.plays).toBe(1)
      handle:Clear()

      expect(second.stops).toBe(1)
      expect(driver.stops).toBe(1)
    end)
  end)
end)
