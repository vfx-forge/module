const knob = require("@mod/knob")
const curve = require("@mod/curve")
const tween = require("@mod/tween")
const curves = require("@mod/curves")
const lifetime = require("@mod/lifetime")
const flipbook_loop = require("@mod/flipbook_loop")
const flipbook_common = require("@mod/common/flipbook")

const function linear()
  return curves.linear()
end

const function noLoop(_, attrs: any)
  return not attrs.FlipbookLoop
end

const common = {}

-- the rows of a flipbook an effect plays over its own texture, made afresh
-- for each effect that has them. a cycle nothing authors runs over the
-- effect's own duration, which the reader has decided by the time a row
-- resolves
function common.rows()
  return {
    FlipbookChangeDuration = knob(function(ctx)
        return ctx.duration
      end)
      :aliases("Flipbook_Change_Duration")
      :unit("seconds")
      :ranged()
      :label("Duration")
      :hint("Seconds for one full flipbook cycle."),
    FlipbookChangeCurve = knob(linear)
      :aliases("Flipbook_Change_Curve")
      :label("Curve")
      :hint("Easing of one flipbook cycle."),
    SyncDuration = knob(false):label("SyncDuration"):hint("Play the flipbook's cycles over the effect duration."),
    FlipbookLoop = knob(false):label("Loop"):hint("Repeat the flipbook cycle."),
    FlipbookLoopCount = knob(0)
      :min(0)
      :hidden(noLoop)
      :label("LoopCount")
      :hint("Cycles to play, 0 repeating until the effect ends."),
  }
end

-- the card those rows sit on, which the plugin shows once the effect has
-- frames
function common.card()
  return {
    {
      title = "Cycle",
      entries = {
        { curve = "FlipbookChangeCurve", duration = "FlipbookChangeDuration" },
        "SyncDuration",
        "FlipbookLoop",
        "FlipbookLoopCount",
      },
    },
  }
end

const function configOf(
  ref: Instance,
  attrs: any,
  span: number,
  setTexture: (texture: string) -> ()
): flipbook_common.FlipbookConfig?
  const frames = flipbook_common.getFlipbookData(ref)

  if frames == nil then
    return nil
  end

  return {
    ref = ref,
    frames = frames,
    effectDuration = span,
    syncDuration = attrs.SyncDuration,

    curve = attrs.FlipbookChangeCurve,
    duration = attrs.FlipbookChangeDuration,

    setTexture = setTexture,
  }
end

-- the frames of `ref`'s flipbook handed to `setTexture` from now on, over
-- `span`, the effect's own duration. answers how long the frames keep the
-- effect, 0 for an instance with none
function common.play(
  scope: lifetime.effect,
  ref: Instance,
  attrs: any,
  span: number,
  setTexture: (texture: string) -> ()
): number
  const config = configOf(ref, attrs, span, setTexture)

  if config == nil then
    return 0
  end

  const write = flipbook_common.createUpdateCallback(config)

  if attrs.FlipbookLoop then
    const cycle, cycles, length =
      flipbook_common.cycles(config.duration, span, config.syncDuration, true, attrs.FlipbookLoopCount)

    -- an endless loop plays as long as the effect does, never longer
    const played = if cycles == 0 then span else length

    flipbook_loop.play(scope, config.curve, cycle, cycles, played, write)

    return played
  end

  const length = flipbook_common.getChangeDuration(config)

  tween.play(scope, curve.new(length, config.curve), write)

  return length
end

-- the frames of `ref`'s flipbook for a constant run, which has no end of its
-- own: a loop cycles, whatever its LoopCount, until `running` answers false,
-- then to the end of the cycle playing then, and a flipbook that does not
-- loop plays once. `done` is called once its last frame is shown, at once for
-- an instance with none
function common.run(
  scope: lifetime.effect,
  ref: Instance,
  attrs: any,
  span: number,
  setTexture: (texture: string) -> (),
  running: () -> boolean,
  done: () -> ()
): number
  const config = configOf(ref, attrs, span, setTexture)

  if config == nil then
    done()
    return 0
  end

  const write = flipbook_common.createUpdateCallback(config)

  if not attrs.FlipbookLoop then
    const length = flipbook_common.getChangeDuration(config)

    tween.play(scope, curve.new(length, config.curve), write, nil, done)

    return length
  end

  const cycle = flipbook_common.cycles(config.duration, span, config.syncDuration, true, 0)
  const eased = curve.new(1, config.curve)

  -- a cycle of no length stands at its end from the start
  if not (cycle > 0) then
    write(eased:at(1))
    done()

    return 0
  end

  local stop: (() -> ())? = nil

  stop = flipbook_loop.endless(scope, cycle, function(elapsed: number, played: number)
    if played == 0 and stop ~= nil and not running() then
      stop()
    end

    write(eased:at(flipbook_common.phase(elapsed, cycle, played)))
  end, done)

  return 0
end

return common
