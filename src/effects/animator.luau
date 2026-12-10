local knob = require("@mod/knob")
local lazy = require("@mod/lazy")
local mods = require("@mod/mods")
local utility = require("@mod/utility")

local timing_common = require("@mod/common/timing")

const MAX_LOOPS = 1000

const function noLoop(_, attrs: any)
  return not attrs.Loop
end

local animator = {}

const play = lazy.unit("animator", function()
  return require("@root/play/animator")
end)

animator.id = "animator"
animator.display = { name = "Property Animator", icon = "animator", order = 95 }
animator.classifier = `RayValue.{utility.PROPERTY_ANIMATOR_TAG}`

animator.attributes = {
  EmitDelay = knob(0):min(0):unit("seconds"):ranged():label("Delay"):hint("Seconds before the animation starts."),
  Target = knob():instance():label("Target"):hint("The instance animated. Empty animates the parent."),
  Property = knob(""):label("Property"):hint("The property of the target that is animated."),
  ResetOnFinish = knob(true)
    :label("ResetOnFinish")
    :hint("Whether the property goes back to what it was once the animation ends."),
  Loop = knob(false):label("Loop"):hint("Play the animation again each time it ends."),
  LoopCount = knob(0):min(0):max(MAX_LOOPS):hidden(noLoop):label("LoopCount"):hint(
    `Times the animation plays, {MAX_LOOPS} at most, or 0 for as many as fit before the effect it sits under ends.`
  ),
}

animator.properties = {}

animator.layout = {
  { title = "Emit", entries = { "EmitDelay" } },
  { title = "Animation", entries = { "Target", "Property", "ResetOnFinish", "Loop", "LoopCount" } },
}

-- read with no emit (a card, the emit window), there is no host to place an
-- end lane against, so only the start lane counts: what play.duration
-- answers then, kept here so a read never loads what an emit plays
function animator.duration(ctx: any, attrs: any)
  if ctx.scope ~= nil then
    return play().duration(ctx, attrs)
  end

  local lanes = if attrs.Property ~= "" then mods.read(ctx.ref, "property", attrs.Property) else nil
  local start = if lanes ~= nil then lanes.start else nil

  if start == nil or #start == 0 or mods.inert(start) then
    return attrs.EmitDelay
  end

  local reach = mods.span(start, 1)

  -- no host says how many fit, so only a count repeats
  if attrs.Loop then
    reach *= timing_common.repeats(reach, attrs.LoopCount)
  end

  return attrs.EmitDelay + reach
end

function animator.emit(ctx: any, attrs: any)
  return play().emit(ctx, attrs)
end

return animator
