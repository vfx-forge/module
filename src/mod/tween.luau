local clock = require("@mod/clock")
local curve = require("@mod/curve")
local reader = require("@mod/reader")
local lifetime = require("@mod/lifetime")
local scheduler = require("@mod/scheduler")

local timing_common = require("@mod/common/timing")

local tween = {}

export type Handle = scheduler.Handle

local function finish(handle: scheduler.Handle, done: (() -> ())?)
  handle:Disconnect()

  if done ~= nil then
    done()
  end
end

-- a curve played on the effect's clock, or on `timeline`, a clock the effect
-- holds below its own, and held by the effect. `fn` sees its first value at
-- once, then one a frame, each after the frame is counted, the last at the
-- curve's end. it ends there, when `fn` answers false or when its clock halts
-- for good, and calls `done` then; a clear stops it with no `done`
function tween.play(
  scope: lifetime.effect,
  eased: curve.Curve,
  fn: (alpha: number, deltaTime: number, elapsed: number) -> boolean?,
  follow: number?,
  done: (() -> ())?,
  timeline: clock.Clock?
): scheduler.Handle
  local duration = eased.duration
  local elapsed = 0
  local handle: scheduler.Handle
  local on = timeline or scope.clock

  local function step(deltaTime: number)
    elapsed = math.min(elapsed + deltaTime, duration)

    local more = fn(eased:at(elapsed / duration), deltaTime, elapsed)

    if more == false or elapsed >= duration or on.halted then
      finish(handle, done)
    end
  end

  handle = lifetime.hold(
    scope,
    if follow ~= nil
      then scheduler.add("follow", step, follow, scope, false, timeline)
      else scheduler.add("compute", step, 0, scope, false, timeline)
  )

  -- an effect already released let it go at once, and it never plays
  if not handle.Connected then
    return handle
  end

  local more = fn(eased:at(if duration > 0 then 0 else 1), 0, 0)

  if more == false or duration <= 0 or on.halted then
    finish(handle, done)
  end

  return handle
end

local function noop() end

-- a curve played as tween.play plays it, the calling thread of the effect
-- parked until it ends: at its end, when `fn` answers false or on a halt. a
-- clear closes the thread with it
function tween.wait(
  scope: lifetime.effect,
  eased: curve.Curve,
  fn: ((alpha: number, deltaTime: number, elapsed: number) -> boolean?)?,
  follow: number?
)
  local ended = lifetime.join(scope)

  tween.play(scope, eased, fn or noop, follow, lifetime.add(ended))
  lifetime.awaitJoin(ended)
end

-- one target driven by one track: its first value at once and, while the
-- track is animated, one a frame until its span is up, the last on the
-- track's end so a frame that overshoots cannot leave the target short of
-- it. answers the tween, or nil for a track that never moves
function tween.drive(
  scope: lifetime.effect,
  track: reader.Track,
  write: (v: any) -> (),
  follow: number?,
  done: (() -> ())?
): scheduler.Handle?
  -- a track a Property Animator claimed is the animator's to write, and a
  -- caller counting on it ending hears that it has
  if track.claimed then
    if done ~= nil then
      done()
    end

    return nil
  end

  if not track.animated then
    write(track.at(0))
    return nil
  end

  return tween.play(scope, curve.new(track.duration, "linear"), function(_, _, elapsed: number)
    write(track.at(elapsed))
  end, follow, done)
end

-- a timeline of `span` seconds played on the effect's clock as a constant run
-- plays it: its first `cycle` seconds over and over while `running` answers
-- true, asked once a frame, then to the end of the cycle playing then and on
-- to `span` once. `fn` hears where the timeline stands at once and then once
-- a frame, and which cycle that is, counted from 0: the last one's through to
-- `span`. the calling thread is parked until the run is out or its clock
-- halts for good
function tween.cycle(
  scope: lifetime.effect,
  cycle: number,
  span: number,
  running: () -> boolean,
  fn: (at: number, turn: number) -> ()
)
  local elapsed = 0
  local last: number? = nil
  local handle: scheduler.Handle

  const ended = lifetime.join(scope)
  const done = lifetime.add(ended)

  const function step(deltaTime: number)
    elapsed += deltaTime

    if last == nil and not running() then
      last = timing_common.cycleEnd(elapsed, cycle)
    end

    const at = math.min(timing_common.cycled(elapsed, cycle, last), span)

    fn(at, timing_common.turn(elapsed, cycle, last))

    if (last ~= nil and at >= span) or scope.clock.halted then
      finish(handle, done)
    end
  end

  handle = lifetime.hold(scope, scheduler.add("compute", step, 0, scope, false))

  -- an effect already released let it go at once, and it never plays
  if not handle.Connected then
    return
  end

  fn(0, 0)
  lifetime.awaitJoin(ended)
end

return tween
