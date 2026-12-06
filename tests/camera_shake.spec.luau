local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox") :: any
local reader = require("@mod/reader")
local harness = require("@tests/harness")
local lifetime = require("@mod/lifetime")
local scheduler = require("@mod/scheduler")
local shake_target = require("@mod/shake_target")
local camera_shake = require("@vfx/camera_shake")

local Shake = require("@pkg/Shake")
local test, expect = harness.test, harness.expect
local CFrame = harness.datatypes.CFrame
local Vector3 = harness.datatypes.Vector3
local Instance = harness.datatypes.Instance

local RunService = game:GetService("RunService")
local camera = workspace.CurrentCamera

local BASE = CFrame.new(0, 5, 10)

local function notRunning()
  return false
end

local function running()
  return true
end

local function unit()
  return 1
end

-- the rows as the reader answers them, the influences as the Vector3 the
-- vendored Shake multiplies by. a falloff of nil leaves it off
local function rows(falloff: number?)
  return {
    EmitDelay = 0,
    EmitDuration = 0,
    FalloffEnabled = falloff ~= nil,
    FalloffDistance = falloff or 30,
    Amplitude = 2.5,
    Frequency = 0.2,
    FadeInTime = 0.3,
    FadeOutTime = 2,
    SustainTime = 1,
    PositionInfluence = Vector3.one,
    RotationInfluence = Vector3.one * 0.2,
    Speed = { animated = false, at = unit },
  }
end

-- a copy of a module loaded afresh, as a game's copy beside the plugin's,
-- with the requires named in `own` answered by the copy's own modules
local function load(path: string, own: { [string]: any }): any
  local env = setmetatable({
    require = function(name: string)
      return own[name] or require(name)
    end,
  }, { __index = getfenv(1) })

  return luau.load(fs.readFile(path), { debugName = path, environment = env })()
end

local otherScheduler = load("src/mod/scheduler.luau", {})
local otherShake = load("src/effects/camera_shake.luau", { ["@mod/scheduler"] = otherScheduler })

local function shakeWith(module: any, parent: Instance?, falloff: number?): lifetime.effect
  local ref = Instance.new("RayValue")
  ref.Parent = parent

  local fx = lifetime.effect(lifetime.emit(nil), 0, nil)

  lifetime.run(fx, function(effect: lifetime.effect)
    module.emit({ ref = ref, scope = effect } :: any, rows(falloff))
  end)

  return fx
end

local function shake(parent: Instance?, falloff: number?): lifetime.effect
  return shakeWith(camera_shake, parent, falloff)
end

local function frames(count: number)
  for _ = 1, count do
    scheduler.frame(0.1)
  end
end

local function near(a: CFrame, b: CFrame): boolean
  return (a.Position - b.Position).Magnitude < 1e-4
    and (a.LookVector - b.LookVector).Magnitude < 1e-4
    and (a.UpVector - b.UpVector).Magnitude < 1e-4
end

-- a session starts from a still camera with no steps of its own
local function start(isRunning: () -> boolean)
  RunService.IsRunning = isRunning
  camera.CFrame = BASE
  camera_shake.init()
end

local function finish(fx: lifetime.effect)
  lifetime.release(fx)
  camera_shake.deinit()
  RunService.IsRunning = notRunning
end

-- lune's Part has no pivot: a lone part's pivot is its CFrame
roblox.implementMethod("Part", "GetPivot", function(part: any)
  return part.CFrame
end)

roblox.implementMethod("Part", "PivotTo", function(part: any, cframe: any)
  part.CFrame = cframe
end)

local TARGET_BASE = CFrame.new(3, 4, 5) * CFrame.Angles(0.3, 0.6, 0.1)

-- a shake on `target`, from an emit given `seed`, with the rows `row` sets
-- over the default ones
local function shakeOn(target: Instance, seed: number?, row: { [string]: any }?): lifetime.effect
  local ref = Instance.new("RayValue")
  local attrs = rows(nil)

  attrs.Target = target

  for k, v in row or {} do
    attrs[k] = v
  end

  local fx = lifetime.effect(lifetime.emit(nil, nil, seed), 0, nil)

  lifetime.run(fx, function(effect: lifetime.effect)
    camera_shake.emit({ ref = ref, scope = effect } :: any, attrs)
  end)

  return fx
end

-- under a folder, since a target out of the place is left alone, and the
-- frame it reads back, which a property stores single precision
local function targetOf(class: string): (any, CFrame)
  local target = Instance.new(class) :: any

  target.CFrame = TARGET_BASE
  target.Parent = Instance.new("Folder")

  return target, target.CFrame
end

-- one running frame: the undo, the steps, the shake on, then the frame drawn
local function drawn(between: (() -> ())?)
  scheduler.compute(0.1)
  scheduler.late(0.1)

  if between then
    between()
  end

  harness.rendered(0.1)
end

harness.suite(function()
  harness.describe("camera_shake", function()
    test("deinit takes the last shake off the editor camera", function()
      start(notRunning)

      local fx = shake(nil, 30)
      frames(3)

      expect(near(camera.CFrame, BASE)).toBe(false)

      finish(fx)

      expect(near(camera.CFrame, BASE)).toBe(true)
    end)

    -- an engine with no PreAnimation, where the post-render undo is never
    -- connected: init still starts, and the next frame's undo takes the
    -- shake off as it did before there was one
    test("with no PreAnimation the shake starts and the next frame's undo takes it off", function()
      local afterRender = (RunService :: any).PreAnimation
      local got: any = {}

      camera_shake.deinit();
      (RunService :: any).PreAnimation = nil

      local ok, err = pcall(function()
        start(running)

        local fx = shake(nil, 30)
        frames(3)

        got.shaken = not near(camera.CFrame, BASE)

        scheduler.compute(0.1)

        got.undone = camera.CFrame == BASE

        finish(fx)
      end);
      (RunService :: any).PreAnimation = afterRender

      if not ok then
        error(err, 0)
      end

      expect(got.shaken).toBe(true)
      expect(got.undone).toBe(true)
    end)

    test("deinit puts a running game's camera back to where the shake found it", function()
      start(running)

      local fx = shake(nil, 30)
      frames(3)

      expect(near(camera.CFrame, BASE)).toBe(false)

      finish(fx)

      expect(camera.CFrame == BASE).toBe(true)
    end)

    test("a copy started in the editor undoes its shakes once the game runs", function()
      start(notRunning)
      RunService.IsRunning = running

      local fx = shake(nil, 30)
      frames(3)

      expect(near(camera.CFrame, BASE)).toBe(false)

      scheduler.compute(0.1)

      expect(camera.CFrame == BASE).toBe(true)

      finish(fx)
    end)

    -- the shake comes off once the frame is drawn, so a camera placed after
    -- that, in Stepped or Heartbeat, is kept exactly where it was placed
    test("a running game keeps a camera somebody else placed after the frame was drawn", function()
      start(running)

      local fx = shake(nil, 30)
      frames(3)

      harness.rendered()

      local other = CFrame.new(7, 8, 9)
      camera.CFrame = other

      finish(fx)

      expect(camera.CFrame == other).toBe(true)
    end)

    -- one placed inside the render step after the shake cannot say whether it
    -- placed the camera or turned it from where it was, so it keeps what was
    -- written and loses the shake under it: a placed camera is off by that one
    -- frame's shake, where a turned one would have built on it
    test("a camera written in the render step after the shake keeps the write, less the shake under it", function()
      start(running)

      local fx = shake(nil, 30)
      frames(3)

      local written = camera.CFrame
      local other = CFrame.new(7, 8, 9)
      camera.CFrame = other

      harness.rendered()

      local after = camera.CFrame

      finish(fx)

      expect(written ~= BASE).toBe(true)
      expect(near(after, BASE * written:Inverse() * other)).toBe(true)
    end)

    test("a shake step that throws keeps shaking once the camera is sound again", function()
      start(notRunning)

      local fx = shake(nil, 30)

      -- a camera with no CFrame to multiply makes the shake step throw
      local warnings = harness.captureWarnings(function()
        camera.CFrame = nil :: any
        frames(2)
      end)

      expect(#warnings).toBe(1)

      camera.CFrame = BASE
      frames(1)

      expect(near(camera.CFrame, BASE)).toBe(false)

      finish(fx)
    end)

    test("an editor frame whose shake throws leaves the camera on its base once the shake ends", function()
      start(notRunning)

      local fx = shake(nil, 30)
      frames(3)

      -- the vendored module hands out no class, so it is patched through an
      -- instance's metatable
      local class = getmetatable(Shake.new() :: any)
      local update = class.Update

      class.Update = function()
        error("boom")
      end

      local warnings = harness.captureWarnings(function()
        frames(1)
      end)

      class.Update = update

      expect(#warnings).toBe(1)
      expect(near(camera.CFrame, BASE)).toBe(true)

      -- past the whole envelope, fade in, sustain and fade out
      frames(40)

      expect(near(camera.CFrame, BASE)).toBe(true)

      finish(fx)
    end)

    test("a deinit then an init does not apply the shake the deinit left", function()
      start(notRunning)

      local fx = shake(nil, 30)
      frames(3)

      camera_shake.deinit()
      camera_shake.init()
      frames(3)

      expect(near(camera.CFrame, BASE)).toBe(true)

      finish(fx)
    end)

    -- `body` run with the editor's Heartbeat, which the shake takes itself off
    -- in once the frame is drawn, fired by hand. the mock and the shake go
    -- even when an expect throws, so no later test runs on them
    local function withEditorHeartbeat(body: (heartbeat: () -> ()) -> ())
      local pending: (() -> ())? = nil

      (RunService :: any).Heartbeat = {
        Once = function(_, fn: () -> ())
          pending = fn

          return {
            Disconnect = function()
              pending = nil
            end,
          }
        end,
      }

      local ok, err = pcall(body, function()
        local fn = pending

        pending = nil

        if fn then
          fn()
        end
      end);

      (RunService :: any).Heartbeat = nil

      if not ok then
        camera_shake.deinit()
        RunService.IsRunning = notRunning

        error(err, 0)
      end
    end

    test("an editor shake leaves a rolled camera exactly where it found it", function()
      withEditorHeartbeat(function(heartbeat: () -> ())
        local rolled = CFrame.new(0, 5, 10) * CFrame.Angles(0.2, 0.5, math.rad(20))

        start(notRunning)
        camera.CFrame = rolled

        local fx = shake(nil, 30)
        local shook = false

        for _ = 1, 40 do
          scheduler.frame(0.1)
          shook = shook or camera.CFrame ~= rolled
          heartbeat()

          expect(camera.CFrame == rolled).toBe(true)
        end

        finish(fx)

        expect(shook).toBe(true)
        expect(camera.CFrame == rolled).toBe(true)
      end)
    end)

    test("an editor camera placed in Heartbeat each frame is shaken from there and kept once the shake ends", function()
      withEditorHeartbeat(function(heartbeat: () -> ())
        local placed = CFrame.new(4, 2, 1) * CFrame.Angles(0.1, 0.3, math.rad(15))

        start(notRunning)
        camera.CFrame = placed

        local fx = shake(nil, 30)

        for _ = 1, 40 do
          scheduler.frame(0.1)
          heartbeat()

          expect(camera.CFrame == placed).toBe(true)

          camera.CFrame = placed
        end

        scheduler.frame(0.1)

        local after = camera.CFrame

        finish(fx)

        expect(after == placed).toBe(true)
      end)
    end)

    -- each copy undoes on its own scheduler at First and shakes at Last + 1,
    -- in either order for either half
    for _, orders in { { false, false }, { false, true }, { true, false }, { true, true } } do
      local undoFlipped, shakeFlipped = orders[1], orders[2]
      local undoing = if undoFlipped then "theirs" else "ours"
      local shaking = if shakeFlipped then "theirs" else "ours"

      test(`two copies leave one camera on its base, {undoing} undoing first and {shaking} shaking first`, function()
        start(running)
        otherShake.init()

        local ours = shake(nil, 30)
        local theirs = shakeWith(otherShake, nil, 30)

        local first = if undoFlipped then otherScheduler else scheduler
        local second = if undoFlipped then scheduler else otherScheduler
        local shaken = 0
        local unshaken = 0

        -- past the whole envelope, fade in, sustain and fade out
        for _ = 1, 40 do
          first.compute(0.1)
          second.compute(0.1)

          if camera.CFrame ~= BASE then
            unshaken += 1
          end

          if shakeFlipped then
            otherScheduler.late(0.1)
            scheduler.late(0.1)
          else
            scheduler.late(0.1)
            otherScheduler.late(0.1)
          end

          if not near(camera.CFrame, BASE) then
            shaken += 1
          end
        end

        first.compute(0.1)
        second.compute(0.1)

        local settled = camera.CFrame == BASE
        local left = next((camera :: any):GetAttributes())

        lifetime.release(theirs)
        otherShake.deinit()
        otherScheduler.stop()
        finish(ours)

        expect(shaken > 0).toBe(true)
        expect(unshaken).toBe(0)
        expect(settled).toBe(true)
        expect(left).toBe(nil)
      end)
    end

    -- a Scriptable camera placed in Heartbeat every frame shows exactly that
    -- camera, shaken, and is found where it was placed
    test("two copies leave a camera another script placed each frame after the render where it was placed", function()
      start(running)
      otherShake.init()

      local ours = shake(nil, 30)
      local theirs = shakeWith(otherShake, nil, 30)
      local kept = 0
      local shaken = 0

      for i = 1, 10 do
        scheduler.compute(0.1)
        otherScheduler.compute(0.1)

        if camera.CFrame == CFrame.new(i - 1, 0, 0) then
          kept += 1
        end

        scheduler.late(0.1)
        otherScheduler.late(0.1)

        if i > 1 and not near(camera.CFrame, CFrame.new(i - 1, 0, 0)) then
          shaken += 1
        end

        harness.rendered(0.1)

        camera.CFrame = CFrame.new(i, 0, 0)
      end

      scheduler.compute(0.1)
      otherScheduler.compute(0.1)

      local last = camera.CFrame
      local left = next((camera :: any):GetAttributes())

      lifetime.release(theirs)
      otherShake.deinit()
      otherScheduler.stop()
      finish(ours)

      expect(kept).toBe(9)
      expect(shaken).toBe(9)
      expect(last == CFrame.new(10, 0, 0)).toBe(true)
      expect(left).toBe(nil)
    end)

    -- a game's camera script turns from where the camera looks, and a script
    -- of the game's own leans the camera on top of it each frame while the
    -- player moves: in Heartbeat, after the shake came off, or inside the
    -- render step after the shake, where the shake under the lean is taken
    -- off with it. either way the camera script never builds on a shake
    for _, where in { "Heartbeat", "the render step" } do
      test(`a camera leaned in {where} each frame looks where it looked once the shake ends`, function()
        start(running)

        local focus = Vector3.new(0, 5, 0)
        local lean = CFrame.Angles(0, 0, math.rad(5))
        local look = camera.CFrame.LookVector
        local fx = shake(nil, 30)

        for _ = 1, 40 do
          scheduler.compute(0.1)

          camera.CFrame = CFrame.lookAt(focus - camera.CFrame.LookVector * 10, focus)

          scheduler.late(0.1)

          if where == "the render step" then
            camera.CFrame *= lean
          end

          harness.rendered(0.1)

          if where == "Heartbeat" then
            camera.CFrame *= lean
          end
        end

        scheduler.compute(0.1)

        local after = camera.CFrame.LookVector

        finish(fx)

        expect((after - look).Magnitude < 1e-3).toBe(true)
      end)
    end

    test("a falloff of zero with the camera on its origin shakes rather than NaN", function()
      start(notRunning)

      local part = Instance.new("Part")
      part.CFrame = BASE

      local fx = shake(part, 0)
      frames(1)

      local position = camera.CFrame.Position

      expect(position.X == position.X and position.Y == position.Y and position.Z == position.Z).toBe(true)
      expect(near(camera.CFrame, BASE)).toBe(false)

      finish(fx)
    end)

    test("a camera past the falloff distance stays still", function()
      start(notRunning)

      local part = Instance.new("Part")
      part.CFrame = BASE + Vector3.new(500, 0, 0)

      local fx = shake(part, 30)
      frames(3)

      expect(near(camera.CFrame, BASE)).toBe(true)

      finish(fx)
    end)

    -- v2 fell off over Falloff studs with no switch. a shake storing what
    -- only v2 wrote, Falloff or a Speed quad, and no switch falls off so; any
    -- other reads the switch as a new shake does, off unless stored on
    test("a shake carrying what only v2 wrote falls off as v2 did, any other as stored", function()
      for _, case in
        {
          { attrs = {}, on = false, distance = 30 },
          { attrs = { Falloff = 30 }, on = true, distance = 30 },
          { attrs = { Falloff = 50 }, on = true, distance = 50 },
          { attrs = { Speed_Start = 0.5, Speed_End = 1 }, on = true, distance = 30 },
          { attrs = { Speed_Duration = 0.4 }, on = true, distance = 30 },
          { attrs = { Falloff = -5 }, on = false, distance = 0 },
          { attrs = { Falloff = "-5" }, on = false, distance = 0 },
          { attrs = { Falloff = 30, FalloffEnabled = false }, on = false, distance = 30 },
          { attrs = { FalloffDistance = 20 }, on = false, distance = 20 },
          { attrs = { FalloffEnabled = true, FalloffDistance = 20 }, on = true, distance = 20 },
        }
      do
        local ref = Instance.new("RayValue")

        for k, v in case.attrs do
          ref:SetAttribute(k, v)
        end

        local attrs = reader.resolve(camera_shake :: any, { ref = ref, obj = ref, effect = camera_shake } :: any)
        local writes = camera_shake.legacyValues(ref:GetAttributes())

        expect(attrs.FalloffEnabled).toBe(case.on)
        expect(attrs.FalloffDistance).toBe(case.distance)
        expect(writes ~= nil).toBe(case.on and case.attrs.FalloffEnabled == nil)
      end
    end)

    test("with falloff off a camera far from the shake shakes all the same", function()
      start(notRunning)

      local part = Instance.new("Part")
      part.CFrame = BASE + Vector3.new(500, 0, 0)

      local fx = shake(part, nil)
      frames(3)

      expect(near(camera.CFrame, BASE)).toBe(false)

      finish(fx)
    end)

    for _, duration in { 0, 5 } do
      test(
        `a Speed resting at 0 ends the shake outright and the camera goes back, with an emit duration of {duration}`,
        function()
          start(notRunning)

          local ref = Instance.new("RayValue")
          local fx = lifetime.effect(lifetime.emit(nil), 0, nil)
          local row = rows(30)

          row.EmitDuration = duration
          row.Speed = {
            animated = false,
            at = function()
              return 0
            end,
          }

          lifetime.run(fx, function(effect: lifetime.effect)
            camera_shake.emit({ ref = ref, scope = effect } :: any, row)
          end)

          frames(3)

          expect(fx.state == lifetime.RUNNING).toBe(false)
          expect(near(camera.CFrame, BASE)).toBe(true)

          finish(fx)
        end
      )
    end

    test("a hook takes the shake as an Offset and the camera is left alone", function()
      start(running)

      local hook = camera_shake.hook()
      local fx = shake(nil, 30)

      frames(3)

      expect(near(camera.CFrame, BASE)).toBe(true)
      expect(hook.Active).toBe(true)
      expect(hook.Value).toBe(nil)
      expect(hook.Priority).toBe(nil)
      expect(near(hook.Offset, CFrame.identity)).toBe(false)

      hook:Disconnect()
      frames(1)

      expect(near(camera.CFrame, BASE)).toBe(false)

      finish(fx)
    end)

    test("a hooked shake is ready by the end of the compute phase", function()
      start(running)

      local hook = camera_shake.hook()
      local fx = shake(nil, 30)

      frames(2)

      local before = hook.Offset

      scheduler.compute(0.1)

      expect(near(hook.Offset, before)).toBe(false)

      scheduler.late(0.1)
      hook:Disconnect()
      finish(fx)
    end)

    test("a hook made in the editor takes the shake already applied back off", function()
      start(notRunning)

      local fx = shake(nil, 30)

      frames(2)

      expect(near(camera.CFrame, BASE)).toBe(false)

      local hook = camera_shake.hook()

      frames(1)

      expect(near(camera.CFrame, BASE)).toBe(true)

      hook:Disconnect()
      finish(fx)
    end)

    for _, class in { "Attachment", "Bone", "Part" } do
      test(`a {class} target shakes while drawn and is back exactly where it stood after every frame`, function()
        start(running)

        local target, stood = targetOf(class)
        local fx = shakeOn(target, 1)
        local shaken = 0
        local back = 0

        -- past the whole envelope, fade in, sustain and fade out
        for _ = 1, 40 do
          drawn(function()
            if not near(target.CFrame, stood) then
              shaken += 1
            end
          end)

          if target.CFrame == stood then
            back += 1
          end
        end

        local ended = fx.state ~= lifetime.RUNNING

        finish(fx)

        expect(shaken > 20).toBe(true)
        expect(back).toBe(40)
        expect(ended).toBe(true)
        expect(camera.CFrame == BASE).toBe(true)
        expect(shake_target.holds(target)).toBe(false)
      end)
    end

    -- the offset at each frame: a seed replays it exactly, another seed
    -- draws another, and it stays inside the envelope, a third of the way up
    -- on the first frame of a 0.3 s fade in, as the vendored noise gives at
    -- most half the amplitude on each axis
    test("a target's offset at each time stays in the envelope, and one seed replays it", function()
      start(running)

      local function offsets(seed: number): { CFrame }
        local target, stood = targetOf("Attachment")
        local fx = shakeOn(target, seed)
        local got = {}

        for _ = 1, 12 do
          drawn(function()
            table.insert(got, stood:Inverse() * target.CFrame)
          end)
        end

        lifetime.release(fx)

        return got
      end

      local first = offsets(7)
      local again = offsets(7)
      local other = offsets(8)

      finish(lifetime.effect(lifetime.emit(nil), 0, nil))

      local replayed, differs, inside = 0, 0, 0

      for i, offset in first do
        local envelope = math.min(i * 0.1 / 0.3, 1)
        local bound = 2.5 * 0.5 * math.sqrt(3) * envelope + 1e-4

        if offset == again[i] then
          replayed += 1
        end

        if not near(offset, other[i]) then
          differs += 1
        end

        if offset.Position.Magnitude <= bound then
          inside += 1
        end
      end

      expect(replayed).toBe(12)
      expect(differs > 6).toBe(true)
      expect(inside).toBe(12)
      expect(near(first[1], CFrame.identity)).toBe(false)
    end)

    -- a tween, an animation or a script in Heartbeat places the target
    -- after the shake came off, so it builds on where the target stood
    test("a target another script places each frame ends exactly where it was last placed", function()
      start(running)

      local target = targetOf("Part")
      local fx = shakeOn(target, 3)
      local shaken = 0

      -- the envelope runs 33 frames, the shaken ones counted while it is on
      for i = 1, 40 do
        drawn(function()
          if i > 1 and i <= 30 and not near(target.CFrame, CFrame.new(i - 1, 0, 0)) then
            shaken += 1
          end
        end)

        target.CFrame = CFrame.new(i, 0, 0)
      end

      drawn()

      local last = target.CFrame

      finish(fx)

      expect(shaken).toBe(29)
      expect(last == CFrame.new(40, 0, 0)).toBe(true)
    end)

    test("a target turned from where it stands each frame ends where the turns alone put it", function()
      start(running)

      local step = CFrame.new(0.1, 0, 0) * CFrame.Angles(0, 0.05, 0)
      local target = targetOf("Attachment")
      local twin = targetOf("Attachment")
      local fx = shakeOn(target, 4)

      for _ = 1, 40 do
        drawn()

        target.CFrame *= step
        twin.CFrame *= step
      end

      drawn()

      local last = target.CFrame

      finish(fx)

      expect(last == twin.CFrame).toBe(true)
    end)

    test("two shakes on one target add up and both come off exactly", function()
      start(running)

      local target, stood = targetOf("Attachment")
      local one = shakeOn(target, 5)
      local two = shakeOn(target, 6, { Amplitude = 1, EmitDuration = 1 })
      local back = 0

      for _ = 1, 40 do
        drawn()

        if target.CFrame == stood then
          back += 1
        end
      end

      lifetime.release(two)
      finish(one)

      expect(back).toBe(40)
    end)

    test("a shake cleared mid frame puts its target back at once", function()
      start(running)

      local target, stood = targetOf("Part")
      local fx = shakeOn(target, 2)

      drawn()
      scheduler.compute(0.1)
      scheduler.late(0.1)

      local shaken = not near(target.CFrame, stood)

      lifetime.release(fx, true)

      local back = target.CFrame == stood

      finish(fx)

      expect(shaken).toBe(true)
      expect(back).toBe(true)
    end)

    test("deinit takes a target's shake off", function()
      start(notRunning)

      local target, stood = targetOf("Attachment")
      local fx = shakeOn(target, 2)

      frames(3)

      local shaken = not near(target.CFrame, stood)

      finish(fx)

      expect(shaken).toBe(true)
      expect(target.CFrame == stood).toBe(true)
    end)

    -- a sequencer scrub runs the shake to the frame it stands at, and every
    -- real frame after shows the target shaken by that frame's offset
    test("a target shake under a scrubbed reel shows the frame scrubbed to and holds it", function()
      start(running)

      local target, stood = targetOf("Attachment")
      local reel = scheduler.reel()
      local emit = lifetime.emit(nil, reel.clock, 9)
      local fx = lifetime.effect(emit, 0, nil)
      local ref = Instance.new("RayValue")
      local attrs = rows(nil)

      attrs.Target = target
      reel.setLive(false)

      lifetime.run(fx, function(effect: lifetime.effect)
        camera_shake.emit({ ref = ref, scope = effect } :: any, attrs)
      end)

      for _ = 1, 5 do
        reel.frame(0.1)
      end

      local seen = {}

      for _ = 1, 3 do
        drawn(function()
          table.insert(seen, target.CFrame)
        end)
      end

      local back = target.CFrame == stood

      lifetime.clear(emit)
      reel.destroy()
      finish(fx)

      expect(near(seen[1], stood)).toBe(false)
      expect(seen[1] == seen[2] and seen[2] == seen[3]).toBe(true)
      expect(back).toBe(true)
    end)

    test("a target that is neither a model, a part nor an attachment shakes nothing", function()
      start(running)

      local fx = shakeOn(Instance.new("Folder"), 2)

      drawn()

      local ended = fx.state ~= lifetime.RUNNING

      finish(fx)

      expect(ended).toBe(true)
      expect(camera.CFrame == BASE).toBe(true)
    end)

    -- Studio's history records no write made under a place child that is not
    -- Archivable, so an editor preview of a shake leaves no undo step
    test("in the editor a target is moved with its place child not Archivable, and Archivable again after", function()
      start(notRunning)

      local service = { Parent = game }
      local seen: { boolean } = {}
      local pivot = TARGET_BASE

      local model = {
        Parent = service,
        Archivable = true,
        PrimaryPart = nil,
        WorldPivot = TARGET_BASE,
      } :: any

      function model.IsA(_, class: string)
        return class == "Model" or class == "PVInstance"
      end

      function model.GetDescendants()
        return {}
      end

      function model.GetPivot()
        return pivot
      end

      function model.PivotTo(self: any, cframe: CFrame)
        table.insert(seen, self.Archivable)
        pivot = cframe
        self.WorldPivot = cframe
      end

      local fx = shakeOn(model, 2)

      frames(3)
      harness.rendered(0.1)

      finish(fx)

      expect(#seen > 0).toBe(true)
      expect(table.find(seen, true)).toBe(nil)
      expect(model.Archivable).toBe(true)
      expect(model.WorldPivot == TARGET_BASE).toBe(true)
    end)

    test("a hook with no shake running is inactive at the identity, and deinit disconnects it", function()
      start(running)

      local hook = camera_shake.hook()

      frames(1)

      expect(hook.Active).toBe(false)
      expect(hook.Offset).toEqual(CFrame.identity)

      camera_shake.deinit()

      expect(hook.Connected).toBe(false)

      RunService.IsRunning = notRunning
    end)
  end)
end)
