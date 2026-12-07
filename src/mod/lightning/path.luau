const Bezier = require("@obj/Bezier")
const path_curve = require("@mod/common/path_curve")

export type Fork = {
  root: number,
  angle: number,
  turn: number,
  share: number,
  target: vector?,
}
export type Shape = {
  detail: number,
  forkDetail: number,
  forks: { Fork },
  offsets: { { vector } },
  waves: { { number } },
}
export type Fitted = { { vector } }

-- a drawn curve the main bolt follows. the curve is drawn in the lightning's own space, and `place` turns it the
-- least way that takes its chord onto the bolt's and scales it to the bolt's length, so the shape keeps its
-- proportions wherever the end goes
export type Bend = {
  bezier: Bezier.Bezier,
  start: vector,
  chord: vector,
  span: number,
  arc: number,
  origin: vector,
  x: vector,
  y: vector,
  z: vector,
  scale: number,
  -- for a main bolt of this many joints, each joint's point on the curve from its start and the frame carried to it
  -- (three columns a joint), both in the drawn space and fixed per bolt, so a fit only carries them into the world
  joints: number,
  points: { vector },
  turns: { vector },
}

const FIRST_ROOT = 3
const FIRST_KINK = 0.75
const DECAY = 0.9
const TINY = 1e-9
const UP = vector.create(0, 1, 0)
const SIDE = vector.create(1, 0, 0)
const BACK = vector.create(0, 0, 1)
const NEAR_VERTICAL = math.cos(math.rad(25))
const REFIT_DISTANCE = 0.01
const CARRY_MIN = 1e-3
-- two unit directions whose dot is under this run opposite. the cross of two opposite float32 vectors is about 1e-7 of
-- noise, which normalized is an axis drawn at random
const REVERSED = -1 + 1e-6
-- a drawn curve whose ends sit this near has no chord to stretch along the bolt
const SHORT_CHORD = 0.01

-- weights sum to 1 and frequencies are cycles per bolt length, which keeps a joint at speed 2 under a twentieth of jagged per millisecond
const OCTAVES = {
  { weight = 0.55, low = 0.8, high = 1.4 },
  { weight = 0.3, low = 1.8, high = 2.8 },
  { weight = 0.15, low = 3.5, high = 4.5 },
}
const WAVE_STRIDE = 4

const path = {}

path.FORK_MIN = math.rad(25)
path.FORK_MAX = math.rad(60)

const function between(next: () -> number, min: number, max: number): number
  return min + (max - min) * next()
end

const function within(offset: vector, bound: number): vector
  const size = vector.magnitude(offset)

  if size <= bound then
    return offset
  end

  return offset * (bound / size)
end

const function subdivide(values: { vector }, low: number, high: number, amplitude: number, next: () -> number)
  if high - low < 2 then
    return
  end

  const mid = (low + high) // 2
  const average = (values[low] + values[high]) * 0.5

  values[mid] = average + vector.create(between(next, -1, 1), between(next, -1, 1), 0) * amplitude

  subdivide(values, low, mid, amplitude * DECAY, next)
  subdivide(values, mid, high, amplitude * DECAY, next)
end

-- the finer levels keep most of the one above, so the sum can pass jagged and is clamped to it
const function zigzag(joints: { vector }, segments: number, next: () -> number, jagged: number)
  joints[1] = vector.zero
  joints[segments + 1] = vector.zero

  subdivide(joints, 1, segments + 1, jagged * FIRST_KINK, next)

  for i = 2, segments do
    joints[i] = within(joints[i] * math.sin(math.pi * (i - 1) / segments), jagged)
  end
end

const function fill(shape: Shape, next: () -> number, jagged: number)
  for c = 1, #shape.forks + 1 do
    const segments = if c == 1 then shape.detail else shape.forkDetail
    const joints = shape.offsets[c] or table.create(segments + 1, vector.zero)

    zigzag(joints, segments, next, jagged)

    shape.offsets[c] = joints
  end
end

const function wavesOf(chains: number, next: () -> number): { { number } }
  const waves = table.create(chains)

  for c = 1, chains do
    const wave = table.create(#OCTAVES * WAVE_STRIDE)

    for _, octave in OCTAVES do
      table.insert(wave, between(next, octave.low, octave.high))
      table.insert(wave, octave.weight * between(next, 0.75, 1))
      table.insert(wave, between(next, 0, 2 * math.pi))
      table.insert(wave, between(next, 0, 2 * math.pi))
    end

    waves[c] = wave
  end

  return waves
end

function path.make(
  next: () -> number,
  spec: { detail: number, forks: number, forkLength: number, jagged: number }
): Shape
  const detail = spec.detail
  const forks = {}
  const lastRoot = detail - 1
  const count = if lastRoot >= FIRST_ROOT then spec.forks else 0

  for i = 1, count do
    forks[i] = {
      root = math.min(lastRoot, FIRST_ROOT + math.floor(next() * (lastRoot - FIRST_ROOT + 1))),
      angle = between(next, path.FORK_MIN, path.FORK_MAX),
      turn = between(next, 0, 2 * math.pi),
      share = spec.forkLength * between(next, 0.6, 1),
    }
  end

  const shape: Shape = {
    detail = detail,
    forkDetail = math.max(2, detail // 2),
    forks = forks,
    offsets = {},
    waves = wavesOf(count + 1, next),
  }

  fill(shape, next, spec.jagged)

  return shape
end

function path.jitter(shape: Shape, next: () -> number, jagged: number)
  fill(shape, next, jagged)
end

function path.flow(shape: Shape, t: number, speed: number, jagged: number)
  const shift = speed * t

  for c, joints in shape.offsets do
    const wave = shape.waves[c]
    const segments = #joints - 1

    joints[1] = vector.zero
    joints[segments + 1] = vector.zero

    for i = 2, segments do
      const along = (i - 1) / segments
      const at = 2 * math.pi * (along - shift)
      local x = 0
      local y = 0

      for k = 1, #wave, WAVE_STRIDE do
        const phase = at * wave[k]
        const amplitude = wave[k + 1]

        x += amplitude * math.sin(phase + wave[k + 2])
        y += amplitude * math.sin(phase + wave[k + 3])
      end

      joints[i] = within(vector.create(x, y, 0) * (jagged * math.sin(math.pi * along)), jagged)
    end
  end
end

-- two perpendiculars to the main bolt's chord, from a fixed reference so its offsets do not flip between frames
const function frame(direction: vector): (vector, vector)
  const reference = if math.abs(vector.dot(direction, UP)) > NEAR_VERTICAL then SIDE else UP
  const first = vector.normalize(vector.cross(direction, reference))

  return first, vector.cross(direction, first)
end

-- an axis carried onto the plane across a direction, so a fork's frame turns with the main bolt's: crossing a fixed
-- reference flipped a fork whenever it swung through the cone, and a reference picked for the whole bolt was
-- ill-conditioned once the bolt tilted, both jumping a flowing fork's joints by studs in a millisecond (2026-10-24)
const function carry(axis: vector, spare: vector, direction: vector): vector
  local flat = axis - direction * vector.dot(axis, direction)

  -- only a latched fork can run along the axis itself
  if vector.magnitude(flat) < CARRY_MIN then
    flat = spare - direction * vector.dot(spare, direction)
  end

  return vector.normalize(flat)
end

const function unit(v: vector): vector
  if vector.magnitude(v) < TINY then
    return UP
  end

  return vector.normalize(v)
end

const function lay(chain: { vector }, offsets: { vector }, from: vector, to: vector, first: vector, second: vector)
  const joints = #offsets
  const span = to - from
  const length = vector.magnitude(span)

  for i = 1, joints do
    chain[i] = from + span * ((i - 1) / (joints - 1)) + (first * offsets[i].x + second * offsets[i].y) * length
  end

  chain[1] = from
  chain[joints] = to

  for i = joints + 1, #chain do
    chain[i] = nil
  end
end

-- a drawn point or direction carried into the world by a placed bend
const function drawnToWorld(bend: Bend, v: vector): vector
  return bend.x * v.x + bend.y * v.y + bend.z * v.z
end

const function worldToDrawn(bend: Bend, v: vector): vector
  return vector.create(vector.dot(v, bend.x), vector.dot(v, bend.y), vector.dot(v, bend.z))
end

const function pointAt(bend: Bend, share: number): vector
  return bend.origin + drawnToWorld(bend, bend.bezier:atUniform(share) - bend.start) * bend.scale
end

const function rotate(v: vector, axis: vector, cos: number, sin: number): vector
  return v * cos + vector.cross(axis, v) * sin + axis * (vector.dot(axis, v) * (1 - cos))
end

const function halfTurn(v: vector, axis: vector): vector
  return axis * (2 * vector.dot(axis, v)) - v
end

-- three axes turned the least way that takes the unit from onto the unit to. one running back along from turns half
-- way round first, about an axis square to it, and then the little left
const function turnOnto(x: vector, y: vector, z: vector, from: vector, to: vector): (vector, vector, vector)
  local heading = from

  if vector.dot(from, to) < REVERSED then
    const axis = frame(from)

    x, y, z, heading = halfTurn(x, axis), halfTurn(y, axis), halfTurn(z, axis), halfTurn(from, axis)
  end

  const axis = vector.cross(heading, to)
  const sin = vector.magnitude(axis)

  if sin < TINY then
    return x, y, z
  end

  const cos = vector.dot(heading, to)
  const around = axis / sin

  return rotate(x, around, cos, sin), rotate(y, around, cos, sin), rotate(z, around, cos, sin)
end

-- the frame is carried from the chord onto the first tangent, then joint to joint by the least turn between their
-- tangents, so nothing world fixed is ever crossed with a tangent: an axis projected onto each tangent's plane swapped
-- for its spare wherever the curve ran along it, jumping joints by studs as the lightning turned
const function ready(bend: Bend, joints: number)
  if bend.joints == joints then
    return
  end

  const bezier = bend.bezier
  const points = table.create(joints)
  const turns = table.create(joints * 3)
  local x, y, z = SIDE, UP, BACK
  local heading = bend.chord

  for i = 1, joints do
    const share = (i - 1) / (joints - 1)
    const tangent = bezier:tangentUniform(share)

    if vector.magnitude(tangent) > TINY then
      x, y, z = turnOnto(x, y, z, heading, tangent)
      heading = tangent
    end

    points[i] = bezier:atUniform(share) - bend.start
    turns[i * 3 - 2] = x
    turns[i * 3 - 1] = y
    turns[i * 3] = z
  end

  bend.joints = joints
  bend.points = points
  bend.turns = turns
end

-- a world direction square to the chord, carried along the curve to joint i
const function carriedAt(bend: Bend, i: number, v: vector): vector
  const turns = bend.turns
  const d = worldToDrawn(bend, v)

  return drawnToWorld(bend, turns[i * 3 - 2] * d.x + turns[i * 3 - 1] * d.y + turns[i * 3] * d.z)
end

-- the main chain along a placed bend: each joint's offsets lie across the curve where it stands, on the chord's frame
-- carried along it, so a bend that runs straight lays what a straight bolt lays
const function layBent(
  chain: { vector },
  offsets: { vector },
  from: vector,
  to: vector,
  bend: Bend,
  first: vector,
  second: vector
)
  const joints = #offsets

  ready(bend, joints)

  const scale = bend.scale
  const length = bend.arc * scale
  const origin = bend.origin
  const x, y, z = bend.x, bend.y, bend.z
  const points = bend.points
  const turns = bend.turns
  const across = worldToDrawn(bend, first)
  const side = worldToDrawn(bend, second)

  for i = 1, joints do
    const offset = offsets[i]
    const d = across * offset.x + side * offset.y
    const p = points[i] * scale + (turns[i * 3 - 2] * d.x + turns[i * 3 - 1] * d.y + turns[i * 3] * d.z) * length

    chain[i] = origin + x * p.x + y * p.y + z * p.z
  end

  chain[1] = from
  chain[joints] = to

  for i = joints + 1, #chain do
    chain[i] = nil
  end
end

const function layForks(shape: Shape, fitted: Fitted, length: number, first: vector, second: vector, bend: Bend?)
  const main = fitted[1]

  if bend then
    ready(bend, #main)
  end

  for i, fork in shape.forks do
    const chain = fitted[i + 1] or {}
    const root = main[fork.root]
    const tangent = unit(main[fork.root + 1] - main[fork.root - 1])
    const across = if bend
      then carry(carriedAt(bend, fork.root, first), carriedAt(bend, fork.root, second), tangent)
      else carry(first, second, tangent)
    const sideways = vector.cross(tangent, across)
    const around = across * math.cos(fork.turn) + sideways * math.sin(fork.turn)
    const direction = tangent * math.cos(fork.angle) + around * math.sin(fork.angle)
    const finishAt = fork.target or root + direction * (length * fork.share)
    const along = unit(finishAt - root)
    const forkFirst = carry(across, sideways, along)

    fitted[i + 1] = chain

    lay(chain, shape.offsets[i + 1], root, finishAt, forkFirst, vector.cross(along, forkFirst))
  end

  for i = #shape.forks + 2, #fitted do
    fitted[i] = nil
  end
end

-- how long the main bolt runs, which its zigzags and its forks are a share of
const function lengthOf(origin: vector, finish: vector, bend: Bend?): number
  return if bend then bend.arc * bend.scale else vector.magnitude(finish - origin)
end

-- a curve to bend the main bolt along, or nil for one that leaves it straight: two points and no handle, as an
-- unset Path reads, or ends too near to stretch between
function path.bend(curve: path_curve.Curve): Bend?
  if #curve == 2 and curve[1].right == nil and curve[2].left == nil then
    return nil
  end

  const points = path_curve.points(curve)
  const start = points[1]
  const chord = points[#points] - start
  const span = vector.magnitude(chord)

  if span < SHORT_CHORD then
    return nil
  end

  const bezier = Bezier.new(points)

  return {
    bezier = bezier,
    start = start,
    chord = chord / span,
    span = span,
    arc = bezier:length(),
    origin = vector.zero,
    x = SIDE,
    y = UP,
    z = BACK,
    scale = 0,
    joints = 0,
    points = {},
    turns = {},
  }
end

-- the bend laid from origin to finish, drawn in the space whose axes are right, up and back: turned the least way
-- that takes its chord onto the bolt's, and scaled so the chord's ends meet the bolt's
function path.place(bend: Bend, origin: vector, finish: vector, right: vector, up: vector, back: vector)
  const toward = finish - origin
  const distance = vector.magnitude(toward)
  const drawn = right * bend.chord.x + up * bend.chord.y + back * bend.chord.z

  bend.origin = origin
  bend.scale = distance / bend.span
  bend.x, bend.y, bend.z = right, up, back

  if distance < TINY then
    return
  end

  bend.x, bend.y, bend.z = turnOnto(right, up, back, drawn, toward / distance)
end

-- the point share of the way along a placed bend by distance, 0 to 1
function path.along(bend: Bend, share: number): vector
  return pointAt(bend, share)
end

-- a bend is laid as placed last, for this origin and finish
function path.fit(shape: Shape, origin: vector, finish: vector, out: Fitted?, bend: Bend?): Fitted
  const fitted: Fitted = out or {}
  const main = fitted[1] or {}
  const first, second = frame(unit(finish - origin))

  fitted[1] = main

  if bend then
    layBent(main, shape.offsets[1], origin, finish, bend, first, second)
  else
    lay(main, shape.offsets[1], origin, finish, first, second)
  end

  layForks(shape, fitted, lengthOf(origin, finish, bend), first, second, bend)

  return fitted
end

-- the forks laid again from the main chain as it now stands, so a main bolt moved after its fit carries their roots
function path.forks(shape: Shape, origin: vector, finish: vector, fitted: Fitted, bend: Bend?)
  const first, second = frame(unit(finish - origin))

  layForks(shape, fitted, lengthOf(origin, finish, bend), first, second, bend)
end

function path.spread(up: vector, right: vector, look: vector, spread: vector, next: () -> number): vector
  const about = math.rad(spread.x) * between(next, -1, 1)
  const around = math.rad(spread.y) * between(next, -1, 1)
  const tilted = up * math.cos(about)
    + vector.cross(right, up) * math.sin(about)
    + right * (vector.dot(right, up) * (1 - math.cos(about)))

  return tilted * math.cos(around)
    + vector.cross(look, tilted) * math.sin(around)
    + look * (vector.dot(look, tilted) * (1 - math.cos(around)))
end

function path.refits(last: vector, now: vector): boolean
  return vector.magnitude(now - last) > REFIT_DISTANCE
end

return path
