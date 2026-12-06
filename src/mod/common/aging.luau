-- a sequence's keypoint as plain numbers, its value a number or a Color3
export type Point = { time: number, value: any, envelope: number }

const LN2 = math.log(2)

-- the engine's cap on a sequence's keypoints
const MAX_POINTS = 20

-- a drag this close to 0 is none
const STILL = 1e-9

const SEED_RANGE = 2147483648

const common = {}

common.MAX_POINTS = MAX_POINTS

-- where a particle stands `t` seconds after it stood at `position` moving at
-- `velocity`, and its velocity then. measured 2026-12-05: Drag halves the
-- velocity's lead over the wind every 1 / Drag seconds and slows what the
-- Acceleration adds the same way, so dv/dt = a - Drag ln 2 (v - wind), and
-- the engine reads both live, for particles already in the air
function common.motion(
  position: vector,
  velocity: vector,
  acceleration: vector,
  wind: vector,
  drag: number,
  t: number
): (vector, vector)
  if math.abs(drag) < STILL then
    return position + velocity * t + acceleration * (0.5 * t * t), velocity + acceleration * t
  end

  const k = drag * LN2

  -- the velocity it settles at, and how much of its lead it keeps after t
  const settled = wind + acceleration / k
  const kept = math.exp(-k * t)
  const lead = velocity - settled

  return position + settled * t + lead * ((1 - kept) / k), settled + lead * kept
end

const function remap(time: number, from: number): number
  return math.clamp((time - from) / (1 - from), 0, 1)
end

-- how far a point strays from the line between its neighbors, which is what
-- dropping it would change
const function stray(points: { Point }, i: number, distance: (a: any, b: any) -> number, blend: any): number
  const before, point, after = points[i - 1], points[i], points[i + 1]
  const span = after.time - before.time
  const t = if span > 0 then (point.time - before.time) / span else 0

  return distance(point.value, blend(before.value, after.value, t))
end

-- a sequence's points from `from` on, the share of its life a particle has
-- lived, stretched over 0 to 1, so a particle born that far into its life with
-- the rest of its life left plays the rest of the sequence. each value is
-- moved by its envelope times `draw`, a particle's one draw from -1 to 1 for
-- the whole sequence (measured: a particle keeps one size from a sequence
-- whose two keypoints share an envelope, so the draw is not per keypoint),
-- and the envelope is left at 0. `blend` mixes two values, `distance` tells
-- how far apart two are, which picks what goes past the engine's cap
function common.shift(
  points: { Point },
  from: number,
  draw: number,
  blend: (a: any, b: any, t: number) -> any,
  distance: (a: any, b: any) -> number
): { Point }
  const count = #points

  const baked = table.create(count)

  for i, point in points do
    baked[i] = if point.envelope ~= 0 then point.value + point.envelope * draw else point.value
  end

  from = math.clamp(from, 0, 1)

  const last = baked[count]

  if from >= 1 or count == 1 then
    const value = if count == 1 then baked[1] else last

    return {
      { time = 0, value = value, envelope = 0 },
      { time = 1, value = value, envelope = 0 },
    }
  end

  const out: { Point } = {}

  for i = 1, count do
    const point = points[i]

    if point.time > from then
      if #out == 0 then
        const before = points[i - 1]
        const span = point.time - before.time
        const t = if span > 0 then (from - before.time) / span else 1

        table.insert(out, { time = 0, value = blend(baked[i - 1], baked[i], t), envelope = 0 })
      end

      table.insert(out, { time = remap(point.time, from), value = baked[i], envelope = 0 })
    end
  end

  if #out == 0 then
    out[1] = { time = 0, value = last, envelope = 0 }
  end

  out[#out].time = 1

  if #out == 1 then
    table.insert(out, { time = 1, value = out[1].value, envelope = 0 })
  end

  while #out > MAX_POINTS do
    local least, index = math.huge, 2

    for i = 2, #out - 1 do
      const away = stray(out, i, distance, blend)

      if away < least then
        least, index = away, i
      end
    end

    table.remove(out, index)
  end

  return out
end

-- the births a steady `rate` a second makes over a frame of `dt` seconds,
-- `carry` being the share of a particle the frames before it owe: each is
-- born where the running count crosses a whole number. fills `ages` with how
-- long before the frame's end each was born, oldest first, and answers the
-- carry the next frame starts from
function common.ticks(carry: number, rate: number, dt: number, ages: { number }): number
  table.clear(ages)

  if rate <= 0 or dt <= 0 then
    return carry
  end

  const total = rate * dt
  const reached = carry + total

  for crossing = 1, math.floor(reached) do
    table.insert(ages, dt * (1 - (crossing - carry) / total))
  end

  return reached - math.floor(reached)
end

-- the whole births a steady `rate` has made after `seconds`, and the carry
-- left, which is what `ticks` from 0 over the same time would have left
function common.skip(rate: number, seconds: number): (number, number)
  if rate <= 0 or seconds <= 0 then
    return 0, 0
  end

  const total = rate * seconds
  const whole = math.floor(total)

  return whole, total - whole
end

-- a Random that depends only on the two integers, so birth number `index` of
-- a run seeded `seed` draws the same wherever the run started
function common.keyed(seed: number, index: number): Random
  const mixed = bit32.bxor((seed * 73856093) % SEED_RANGE, (index * 19349663) % SEED_RANGE)

  return Random.new(mixed)
end

return common
