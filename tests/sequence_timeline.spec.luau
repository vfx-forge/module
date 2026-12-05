const format = require("@mod/sequence/format")
const harness = require("@tests/harness")
const timeline = require("@mod/sequence/timeline")
const describe, test, expect = harness.describe, harness.test, harness.expect

const FPS = 60

const function item(kind: string, frame: number, attrs: { [string]: any }?): any
  const row = { kind = kind, frame = frame, name = `${kind}${frame}`, order = 0, keys = {} }

  for field, value in attrs or {} do
    row[field] = value
  end

  return row
end

const function planOf(items: { any }, length: number): timeline.Plan
  return timeline.plan({ fps = FPS, length = length, groups = { { items = items } } } :: any)
end

const function clipAt(plan: timeline.Plan, hit: { timeline.Mark }): { number }
  const frames = {}

  for _, mark in hit do
    table.insert(frames, mark.frame)
  end

  return frames
end

const function reading(time: number, playing: boolean?, attrs: { [string]: any }?): timeline.Reading
  const out = { time = time, playing = playing ~= false, speed = 1, length = 2, looped = false }

  for field, value in attrs or {} do
    out[field] = value
  end

  return out
end

harness.suite(function()
  describe("sequence timeline", function()
    test("an own clock fires each clip once at its frame", function()
      const plan = planOf({ item("clip", 30) }, 120)
      const clock = timeline.start(plan, 0, false)

      expect(#timeline.own(clock, plan, 0.25)).toBe(0)
      expect(#timeline.own(clock, plan, 0.25)).toBe(1)
      expect(#timeline.own(clock, plan, 0.25)).toBe(0)
    end)

    test("a clip on the first frame fires on the first step", function()
      const plan = planOf({ item("clip", 0) }, 120)

      expect(#timeline.own(timeline.start(plan, 0, false), plan, 0)).toBe(1)
    end)

    test("a track's time plus its rig's start is the sequence's time", function()
      const plan = planOf({}, 120)
      const clock = timeline.start(plan, 10, true)

      timeline.follow(clock, plan, reading(0.5), 10, 0)

      expect(clock.frame).toBe(40)
    end)

    test("a track sped up fires by its own time", function()
      const plan = planOf({ item("clip", 30) }, 120)
      const clock = timeline.start(plan, 0, true)

      expect(#timeline.follow(clock, plan, reading(0.1, true, { speed = 2 }), 0, 0)).toBe(0)
      expect(#timeline.follow(clock, plan, reading(0.6, true, { speed = 2 }), 0, 0)).toBe(1)
      expect(clock.speed).toBe(2)
    end)

    test("a track not yet seen playing holds the clock at its start", function()
      const plan = planOf({ item("clip", 5), item("clip", 20) }, 120)
      const clock = timeline.start(plan, 10, true)

      for _ = 1, 5 do
        timeline.follow(clock, plan, reading(0, false), 10, 1)
      end

      expect(clock.ended).toBe(false)
      expect(clock.following).toBe(true)
      expect(clock.frame).toBe(10)
      expect(clipAt(plan, timeline.follow(clock, plan, reading(0, false), 10, 1))).toEqual({})
    end)

    test("a track stopped early drops what it did not reach and ends", function()
      const plan = planOf({ item("clip", 90) }, 240)
      const clock = timeline.start(plan, 0, true)

      timeline.follow(clock, plan, reading(0.5), 0, 0)

      expect(#timeline.follow(clock, plan, reading(1.0, false), 0, 0)).toBe(0)
      expect(clock.ended).toBe(true)
      expect(#timeline.follow(clock, plan, reading(1.0, false), 0, 0)).toBe(0)
    end)

    test("a track that runs to its end hands over to the own clock until the length", function()
      const plan = planOf({ item("clip", 100) }, 120)
      const clock = timeline.start(plan, 0, true)

      timeline.follow(clock, plan, reading(0.5, true, { length = 1 }), 0, 0)
      timeline.follow(clock, plan, reading(0.99, true, { length = 1 }), 0, 0)
      timeline.follow(clock, plan, reading(0, false, { length = 1 }), 0, 0)

      expect(clock.following).toBe(false)
      expect(clock.ended).toBe(false)
      expect(#timeline.own(clock, plan, 0.5)).toBe(0)
      expect(#timeline.own(clock, plan, 0.5)).toBe(1)
      expect(clock.ended).toBe(false)
      expect(#timeline.own(clock, plan, 1)).toBe(0)
      expect(clock.ended).toBe(true)
    end)

    test("after the track stops the clock's speed is back to 1", function()
      const plan = planOf({}, 120)
      const clock = timeline.start(plan, 0, true)

      timeline.follow(clock, plan, reading(0.5, true, { speed = 3, length = 1 }), 0, 0)
      expect(clock.speed).toBe(3)

      timeline.follow(clock, plan, reading(1, false, { length = 1 }), 0, 0)
      expect(clock.speed).toBe(1)
    end)

    test("a looped track fires its clips again each lap", function()
      const plan = planOf({ item("clip", 3), item("clip", 30) }, 600)
      const clock = timeline.start(plan, 0, true)
      const loop = { length = 1, looped = true }

      expect(clipAt(plan, timeline.follow(clock, plan, reading(0.05, true, loop), 0, 0))).toEqual({ 3 })
      expect(clipAt(plan, timeline.follow(clock, plan, reading(0.9, true, loop), 0, 0))).toEqual({ 30 })
      expect(clipAt(plan, timeline.follow(clock, plan, reading(0.1, true, loop), 0, 0))).toEqual({ 3 })
      expect(clock.lap).toBe(1)
      expect(clipAt(plan, timeline.follow(clock, plan, reading(0.6, true, loop), 0, 0))).toEqual({ 30 })
    end)

    test("a loop wrap fires the rest of the lap before the new one", function()
      const plan = planOf({ item("clip", 3), item("clip", 58) }, 600)
      const clock = timeline.start(plan, 0, true)
      const loop = { length = 1, looped = true }

      timeline.follow(clock, plan, reading(0.5, true, loop), 0, 0)

      expect(clipAt(plan, timeline.follow(clock, plan, reading(0.1, true, loop), 0, 0))).toEqual({ 58, 3 })
    end)

    test("a hitch fires every mark it crossed in frame order", function()
      const plan = planOf({
        item("event", 50),
        item("clip", 20, { mode = "hold", ending = 30 }),
        item("clip", 40),
      }, 300)
      const clock = timeline.start(plan, 0, false)

      timeline.own(clock, plan, 0.1)

      const hit = timeline.own(clock, plan, 2)
      const kinds = {}

      for _, mark in hit do
        table.insert(kinds, `{mark.kind}{mark.frame}`)
      end

      expect(kinds).toEqual({ "clip20", "off30", "clip40", "event50" })
    end)

    test("on one frame the order is part, clip, off, event", function()
      const plan = planOf({
        item("event", 10),
        item("clip", 10),
        item("clip", 2, { mode = "hold", ending = 10 }),
        item("part", 0, { keys = { { frame = 10 } } }),
      }, 300)

      const kinds = {}

      for _, mark in plan.marks do
        table.insert(kinds, mark.kind)
      end

      expect(kinds).toEqual({ "clip", "part", "clip", "off", "event" })
    end)

    test("marks before the clock's start fire on the first step in frame order", function()
      const plan = planOf({ item("clip", 6), item("clip", 0) }, 120)
      const clock = timeline.start(plan, 12, true)

      expect(clipAt(plan, timeline.follow(clock, plan, reading(0), 12, 0))).toEqual({ 0, 6 })
      expect(#timeline.follow(clock, plan, reading(0.1), 12, 0)).toBe(0)
    end)

    test("a hold's off mark is cut to the length", function()
      const plan = planOf({ item("clip", 100, { mode = "hold", ending = 500 }) }, 300)

      expect(plan.marks[2].kind).toBe("off")
      expect(plan.marks[2].frame).toBe(300)
    end)
  end)
end)
