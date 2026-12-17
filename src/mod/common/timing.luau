local numeric_common = require("@mod/common/numeric")

-- a cycle that fits its room to within this share of itself still counts as
-- fitting, so three cycles of 0.1 fit in 0.3
const FIT_SLACK = 1e-6

local common = {}

-- a duration that cannot be run is run as zero, which lands a tween on its end
-- value on its first frame instead of dividing by it
function common.duration(d: number): number
  if not numeric_common.finite(d) or d < 0 then
    return 0
  end

  return d
end

function common.progress(elapsed: number, duration: number): number
  if duration <= 0 then
    return 1
  end

  return math.clamp(elapsed / duration, 0, 1)
end

-- how many times a looped lane of `cycle` seconds plays: `count` of them, or
-- for a count of 0 as many whole ones as fit in `room`, the seconds it has to
-- play in, and one where nothing says how long that is. `capped` holds a
-- count to what fits as well, for a lane something else plays after
function common.repeats(cycle: number, count: number?, room: number?, capped: boolean?): number
  if not numeric_common.finite(cycle) or cycle <= 0 then
    return 1
  end

  const fit = if room ~= nil and numeric_common.finite(room) then math.floor(room / cycle + FIT_SLACK) else nil
  local cycles = if count ~= nil and numeric_common.finite(count) then math.floor(count) else 0

  if cycles <= 0 then
    cycles = fit or 1
  elseif capped and fit ~= nil then
    cycles = math.min(cycles, fit)
  end

  return math.max(cycles, 1)
end

-- roblox tweens do not report their first frame as finished, so a zero
-- duration is done only once some time has been counted against it
function common.done(elapsed: number, duration: number): boolean
  if duration > 0 then
    return elapsed >= duration
  end

  return elapsed > duration
end

-- where a constant run's timeline stands `elapsed` seconds in: its first
-- `cycle` seconds over and over, and from `last`, the end of the cycle that
-- was playing when the run was switched off, on past `cycle` once. a cycle of
-- no length stands at its start until then
function common.cycled(elapsed: number, cycle: number, last: number?): number
  if last ~= nil and elapsed >= last then
    return cycle + (elapsed - last)
  end

  if not (cycle > 0) then
    return 0
  end

  return elapsed % cycle
end

-- which cycle of a constant run `elapsed` seconds in stands in, counted from
-- 0: from the switch off, the one that was playing then, ending at `last`
function common.turn(elapsed: number, cycle: number, last: number?): number
  if not (cycle > 0) then
    return 0
  end

  if last ~= nil then
    return math.max(math.round(last / cycle) - 1, 0)
  end

  return elapsed // cycle
end

-- the end of the cycle playing `elapsed` seconds in, where a constant run
-- switched off then stops repeating: a cycle just ended is the last, and one
-- switched off before its first cycle ends plays that cycle out
function common.cycleEnd(elapsed: number, cycle: number): number
  if not (cycle > 0) then
    return elapsed
  end

  return math.max(math.ceil(elapsed / cycle), 1) * cycle
end

return common
