const harness = require("@tests/harness")
const scheduler = require("@mod/scheduler")
const player = require("@mod/sequence/player")

const describe, test, expect = harness.describe, harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

const roblox = require("@lune/roblox") :: any

type Fake = {
  TimePosition: number,
  IsPlaying: boolean,
  Speed: number,
  Length: number,
  Looped: boolean,
  Animation: { Destroy: (any) -> () },
  Play: (any) -> (),
  Stop: (any) -> (),
  AdjustSpeed: (any, number) -> (),
  plays: number,
  stops: number,
  speeds: { number },
  destroyed: number,
}

type Load = { model: Model, id: number, track: Fake }

-- a given track is a real AnimationTrack, which lune cannot stop: each Stop
-- is counted here instead
const givenStops: { [Instance]: number } = {}

roblox.implementMethod("AnimationTrack", "Stop", function(track: Instance)
  givenStops[track] = (givenStops[track] or 0) + 1
end)

const function fake(): Fake
  const track = {
    TimePosition = 0,
    IsPlaying = false,
    Speed = 1,
    Length = 2,
    Looped = false,
    plays = 0,
    stops = 0,
    speeds = {},
    destroyed = 0,
  } :: Fake

  track.Animation = {
    Destroy = function()
      track.destroyed += 1
    end,
  }

  function track.Play(self: Fake)
    self.plays += 1
    self.IsPlaying = true
  end

  function track.Stop(self: Fake)
    self.stops += 1
    self.IsPlaying = false
  end

  function track.AdjustSpeed(self: Fake, speed: number)
    table.insert(self.speeds, speed)
    self.Speed = speed
  end

  return track
end

-- a host whose load writes down each call and answers a fake track, or one
-- with no load with `none`
const function hostOf(none: boolean?): (any, { Load })
  const loads: { Load } = {}

  const host = {
    setup = true,
    emit = function() end,
    enable = function() end,
    disable = function() end,
    load = if none
      then nil
      else function(model: Model, id: number)
        const track = fake()

        table.insert(loads, { model = model, id = id, track = track })

        return track
      end,
  }

  return host, loads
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

      const track = loads[1].track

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

      const track = loads[1].track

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
      const host, loads = hostOf()
      const handle = player
        .new(exported({ { "notk", { animation_id = 123 } }, { "R6", { animation_id = 456, start = 12 } } }), host)
        :Play({
          origin = CFrame.new(),
          rigs = { notk = { model = harness.make("Model") }, R6 = { model = harness.make("Model") } },
        })

      const driver, second = loads[1].track, loads[2].track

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

    test("loaded tracks stop when the play ends, on Stop and on Clear, and a given track is left alone", function()
      const host, loads = hostOf()
      const sequence = player.new(
        exported({ { "notk", { animation_id = 123 } }, { "R6", { animation_id = 456 } }, { "Hero", {} } }),
        host
      )

      for _, ending in { "run out", "Stop", "Clear" } do
        table.clear(loads)

        const given = harness.make("AnimationTrack")
        const handle = sequence:Play({
          origin = CFrame.new(),
          rigs = {
            notk = { model = harness.make("Model") },
            R6 = { model = harness.make("Model") },
            Hero = { model = harness.make("Model"), track = given },
          },
        })

        const driver, second = loads[1].track, loads[2].track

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

        expect(handle:IsPlaying()).toBe(false)

        for _, track in { driver, second } do
          expect(track.stops).toBe(1)
          expect(track.destroyed).toBe(1)
        end

        expect(givenStops[given]).toBe(nil)
        handle:Clear()
      end
    end)

    test("a model with no Animator warns once and the rig follows the sequence's own clock", function()
      const host = hostOf(true)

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
  end)
end)
