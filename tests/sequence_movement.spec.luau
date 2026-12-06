const keys = require("@mod/sequence/keys")
const format = require("@mod/sequence/format")
const player = require("@mod/sequence/player")
const harness = require("@tests/harness")
const options = require("@mod/sequence/options")
const movement = require("@mod/sequence/movement")
const scheduler = require("@mod/scheduler")

const describe, test, expect = harness.describe, harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

const HOST = {
  setup = true,
  emit = function() end,
  enable = function() end,
  disable = function() end,
}

type Call = { target: CFrame, frame: number, last: boolean }

const function near(a: CFrame, b: CFrame): boolean
  return a:ToObjectSpace(b).Position.Magnitude < 1e-5
end

const function raises(run: () -> (), needle: string)
  const ok, err = pcall(run)

  expect(ok).toBe(false)
  expect(string.find(tostring(err), needle, 1, true) ~= nil).toBe(true)
end

-- x = 0 at frame 0 and x = 6 at frame 60, Linear
const function dash(): { keys.key }
  return {
    { frame = 0, value = CFrame.identity, style = "Linear", direction = "In" },
    { frame = 60, value = CFrame.new(6, 0, 0), style = "Linear", direction = "In" },
  }
end

const function rigOf(model: any, list: { keys.key }, spot: CFrame?): movement.Rig
  return {
    kind = "rig",
    model = model,
    spot = spot or CFrame.identity,
    toRoot = CFrame.identity,
    keys = list,
    movement = movement.AUTO,
    write = nil,
    done = false,
  }
end

const function partOf(list: { keys.key }): movement.Part
  return {
    kind = "part",
    name = "orb",
    clone = nil,
    first = nil,
    keys = list,
    movement = movement.AUTO,
    write = nil,
    done = false,
  }
end

-- a Mover that writes down every call it gets
const function recorder(): (movement.Mover, { Call })
  const calls: { Call } = {}

  return function(_, target: CFrame, frame: number, last: boolean)
    table.insert(calls, { target = target, frame = frame, last = last })
  end,
    calls
end

-- a stand-in for a model or clone that writes down where it is put, since
-- lune has no PivotTo
const function pivoted(): (any, { CFrame })
  const put: { CFrame } = {}

  return {
    PivotTo = function(_, at: CFrame)
      table.insert(put, at)
    end,
  }, put
end

const function row(parent: Instance?, class: string, name: string, attrs: { [string]: any }): Instance
  const inst = harness.make(class, parent)

  inst.Name = name

  for field, value in attrs do
    inst:SetAttribute(field, value)
  end

  return inst
end

const function key(parent: Instance, frame: number, value: CFrame)
  const inst = row(parent, "CFrameValue", tostring(frame), { style = "Linear" }) :: CFrameValue

  inst.Value = value
end

-- notk starts at frame 12 and dashes along x, R6 has no keys
const function duel(): player.Sequence
  const root = row(nil, "Folder", "Root", {})
  const sequence = row(root, "Folder", "Duel", { version = 1, fps = 60, length = 90, runtime = "3.3.0" })
  const notk = row(sequence, "Folder", "notk", { kind = "rig", order = 1, start = 12 })

  row(sequence, "Folder", "R6", { kind = "rig", order = 2 })
  key(notk, 0, CFrame.identity)
  key(notk, 60, CFrame.new(6, 0, 0))

  return player.new(root, HOST)
end

-- notk alone, laid out at the origin, dashing along x
const function dashing(): player.Sequence
  const root = row(nil, "Folder", "Root", {})
  const sequence = row(root, "Folder", "Dash", { version = 1, fps = 60, length = 90, runtime = "3.3.0" })
  const notk = row(sequence, "Folder", "notk", { kind = "rig", order = 1, rest = CFrame.new() })

  key(notk, 0, CFrame.identity)
  key(notk, 60, CFrame.new(6, 0, 0))

  return player.new(root, HOST)
end

const function liveModel(at: CFrame, anchored: boolean): Model
  const model = harness.make("Model") :: Model
  const root = harness.make("Part", model) :: Part

  root.Name = "HumanoidRootPart"
  root.CFrame = at
  root.Anchored = anchored

  return model
end

harness.suite(function()
  describe("how a sequence moves each rig and keyed part", function()
    test("MovementKeys gives each key's time in seconds, its offset and its easing", function()
      const sequence = duel()
      const list = sequence:MovementKeys("notk")

      expect(#list).toBe(2)
      expect(list[1].time).toBe(0)
      expect(list[1].offset).toBe(CFrame.identity)
      expect(list[1].style).toBe("Linear")
      expect(list[1].direction).toBe(format.DEFAULT_DIRECTION)
      expect(list[2].time).toBe(1)
      expect(list[2].offset).toBe(CFrame.new(6, 0, 0))

      -- a fresh table each call
      expect(sequence:MovementKeys("notk") ~= list).toBe(true)
      expect(#sequence:MovementKeys("R6")).toBe(0)

      raises(function()
        sequence:MovementKeys("nope")
      end, "nope is not a rig in this sequence")
    end)

    test("a missing origin raises naming the first rig", function()
      const sequence = duel()

      raises(function()
        sequence:Play({ rigs = { R6 = { model = harness.make("Model") } } })
      end, "map rigs.notk.model or pass origin")
    end)

    test("a rig standing off its spot snaps there on the first frame under auto", function()
      const character, put = pivoted()
      const spot = CFrame.new(20, 0, 5)
      const rig = rigOf(character, dash(), spot)

      movement.set(rig, movement.AUTO, character)
      movement.apply({ notk = rig }, {}, 0)

      expect(#put).toBe(1)
      expect(near(put[1], spot)).toBe(true)

      -- a model with an anchored root is this client's to move, any other
      -- model is left to its owner
      expect(movement.writer(liveModel(spot, true), movement.AUTO, nil, "rig") ~= nil).toBe(true)
      expect(movement.writer(liveModel(spot, false), movement.AUTO, nil, "rig")).toBe(nil)
      expect(movement.writer(harness.make("Model"), movement.AUTO, nil, "part") ~= nil).toBe(true)
      expect(movement.writer(nil, movement.AUTO, character, "rig")).toBe(nil)
    end)

    test("a rig on none places from its live root", function()
      const model = liveModel(CFrame.new(2, 0, 0), false)
      const rig = rigOf(model, dash())
      const keyed = CFrame.new(4, 0, 0)

      movement.set(rig, movement.NONE, nil)

      expect(rig.write).toBe(nil)
      expect(near(movement.rootAt(rig, 40), CFrame.new(2, 0, 0))).toBe(true)

      movement.set(rig, movement.AUTO, nil)

      expect(near(movement.rootAt(rig, 40), keyed)).toBe(true)

      movement.set(rig, function() end, nil)

      expect(near(movement.rootAt(rig, 40), keyed)).toBe(true)

      -- a model with no root on none is placed from the keys
      const rootless = rigOf(harness.make("Model"), dash())

      movement.set(rootless, movement.NONE, nil)

      expect(near(movement.rootAt(rootless, 40), keyed)).toBe(true)
    end)

    test("a Mover is called each frame, once with last, and never after a switch", function()
      const spot = CFrame.new(0, 0, -10)
      const mover, calls = recorder()
      const rig = rigOf(harness.make("Model"), dash(), spot)

      movement.set(rig, mover, nil)

      for _, frame in { 0, 30, 59, 61, 90 } do
        movement.apply({ notk = rig }, {}, frame)
      end

      expect(#calls).toBe(4)

      for i, frame in { 0, 30, 59, 61 } do
        expect(calls[i].frame).toBe(frame)
        expect(calls[i].last).toBe(frame == 61)
        expect(near(calls[i].target, spot * (keys.at(rig.keys, frame) :: CFrame))).toBe(true)
      end

      const switched, after = recorder()
      const again = rigOf(harness.make("Model"), dash(), spot)

      movement.set(again, switched, nil)
      movement.apply({ notk = again }, {}, 0)
      movement.apply({ notk = again }, {}, 30)
      movement.set(again, movement.NONE, nil)

      for _, frame in { 31, 59, 61, 90 } do
        movement.apply({ notk = again }, {}, frame)
      end

      expect(#after).toBe(2)
      expect(after[1].last).toBe(false)
      expect(after[2].last).toBe(false)
    end)

    test("a Mover that throws warns once and leaves its rig on none, and the play goes on", function()
      local calls = 0

      const throwing = function()
        calls += 1
        error("the part is gone")
      end

      const rig = rigOf(harness.make("Model"), dash())

      movement.set(rig, throwing, nil)

      const warnings = harness.captureWarnings(function()
        for _, frame in { 0, 30, 61 } do
          movement.apply({ notk = rig }, {}, frame)
        end
      end)

      expect(calls).toBe(1)
      expect(rig.movement).toBe(movement.NONE)
      expect(#warnings).toBe(1)
      expect(string.find(warnings[1], "rig notk's movement failed", 1, true) ~= nil).toBe(true)

      local handle: player.Handle

      const played = harness.captureWarnings(function()
        handle = dashing():Play({
          origin = CFrame.new(),
          rigs = { notk = { model = harness.make("Model"), movement = throwing } },
        })

        scheduler.start()

        for _ = 1, 10 do
          harness.render(1 / 60)
        end

        scheduler.stop()
      end)

      expect(handle:IsPlaying()).toBe(true)
      expect(#played).toBe(1)
      handle:Clear()
    end)

    test("a rig with no keys is never moved, nor handed to a Mover", function()
      const spot = CFrame.new(3, 1, 4)
      const character, put = pivoted()
      const mover, calls = recorder()
      const still = rigOf(character, {}, spot)
      const handed = rigOf(harness.make("Model"), {}, spot)

      movement.set(still, movement.AUTO, character)
      movement.set(handed, mover, nil)

      for _, frame in { 0, 1, 90 } do
        movement.apply({ notk = still, R6 = handed }, {}, frame)
      end

      expect(#put).toBe(0)
      expect(#calls).toBe(0)
    end)

    test("from a demo's origin a keyed rig starts where it stands and a keyless one never moves", function()
      const root = row(nil, "Folder", "Root", {})
      const sequence = row(root, "Folder", "Duel", { version = 1, fps = 60, length = 90, runtime = "3.3.0" })
      const rest = CFrame.new(0, 3, 0)
      const notk = row(sequence, "Folder", "notk", { kind = "rig", order = 1, rest = rest })

      row(sequence, "Folder", "R6", { kind = "rig", order = 2, rest = CFrame.new(5, 0, 0) })
      key(notk, 30, CFrame.new(2, 0, -1) * CFrame.Angles(0, 0.5, 0))
      key(notk, 60, CFrame.new(8, 0, -1))

      const played = player.new(root, HOST)
      const standing = CFrame.new(40, 2, -7) * CFrame.Angles(0, 1.2, 0)
      const first = played:MovementKeys("notk")[1].offset
      const mover, calls = recorder()
      const still, stillCalls = recorder()
      const handle = played:Play({
        origin = standing * first:Inverse() * rest:Inverse(),
        rigs = {
          notk = { model = harness.make("Model"), movement = mover },
          R6 = { model = harness.make("Model"), movement = still },
        },
      })

      scheduler.start()

      for _ = 1, 3 do
        harness.render(1 / 60)
      end

      scheduler.stop()

      expect(#calls).toBe(3)
      expect(near(calls[1].target, standing)).toBe(true)
      expect(calls[1].target.LookVector:Dot(standing.LookVector) > 1 - 1e-6).toBe(true)
      expect(#stillCalls).toBe(0)
      handle:Clear()
    end)

    test("a part on none stays at its first key", function()
      const clone, put = pivoted()
      const first = CFrame.new(5, 0, 5)
      const part = partOf({
        { frame = 10, value = CFrame.new(1, 0, 0), style = "Linear", direction = "In" },
        { frame = 70, value = CFrame.new(9, 0, 0), style = "Linear", direction = "In" },
      })

      part.movement = movement.NONE

      -- put out a frame late, still at its first key
      movement.out(part, clone, first, 12)

      for _, frame in { 12, 40, 71 } do
        movement.apply({}, { part }, frame)
      end

      expect(#put).toBe(1)
      expect(near(put[1], first * CFrame.new(1, 0, 0))).toBe(true)

      -- on auto it follows its keys to the last one and stops there
      const follows, moved = pivoted()
      const auto = partOf(part.keys)

      movement.out(auto, follows, first, 10)

      for _, frame in { 10, 40, 71, 80 } do
        movement.apply({}, { auto }, frame)
      end

      expect(#moved).toBe(4)
      expect(near(moved[3], first * CFrame.new(5, 0, 0))).toBe(true)
      expect(near(moved[4], first * CFrame.new(9, 0, 0))).toBe(true)
    end)

    test("every level of the table raises on a key it does not know", function()
      const data = {
        groups = {
          { name = "notk", kind = format.RIG, items = {}, keys = {}, start = 0 },
          {
            name = "World",
            kind = format.WORLD,
            items = { { name = "orb", kind = format.PART, keys = {} } },
            keys = {},
            start = 0,
          },
        },
      } :: any

      const model = harness.make("Model")
      const track = harness.make("AnimationTrack")
      const mover = function() end

      const function check(given: any)
        return function()
          options.check(data, given)
        end
      end

      raises(check({ anchor = CFrame.identity }), "anchor is not a Play option")
      raises(check({ rigs = { notk = { model = model, trak = track } } }), "rigs.notk.trak is not a rig option")
      raises(check({ rigs = { nope = { model = model } } }), "rigs.nope is not a rig in this sequence")
      raises(check({ rigs = { notk = {} } }), "rigs.notk has no model")
      raises(check({ parts = { orb = { move = mover } } }), "parts.orb.move is not a part option")
      raises(check({ parts = { orbb = {} } }), "parts.orbb is not a keyed part in this sequence")
      raises(
        check({ rigs = { notk = { model = model, movement = "teleport" } } }),
        `rigs.notk.movement takes "auto", "none" or a function, not "teleport"`
      )

      const checked = options.check(data, {
        rigs = { notk = { model = model, movement = "none" } },
        parts = { orb = { movement = mover } },
      })

      expect(checked.rigs.notk.movement).toBe("none")
      expect(checked.parts.orb).toBe(mover)
      expect(options.check(data, nil).parts.orb).toBe("auto")
      expect(options.check(data, { rigs = { notk = { model = model } } }).rigs.notk.movement).toBe("auto")
    end)
  end)
end)
