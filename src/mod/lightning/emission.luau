const bezier_common = require("@mod/common/bezier")

export type Emission = {
  draw: (CFrame, Vector3, any) -> CFrame,
  options: any,
  random: Random,
  face: string,
  aimed: boolean,
}

-- where one strike starts, in the ref's own space: under Direction the bolt's own frame, which it starts at and shoots
-- along the up axis of, else a start that moves alone, as StartOffset does, the end staying where the Target puts it
export type Placement = { lift: CFrame?, nudge: Vector3? }

-- one bolt's starts, strike by strike, and the strike the last was drawn for
export type Starts = { shape: Emission, strike: number, placed: Placement? }

const TINY = 1e-6
const SEED_MAX = 2 ^ 31 - 2
const HALF_TURN = CFrame.Angles(math.pi, 0, 0)

const emission = {}

-- the least turn taking the up axis onto direction, so a bolt facing up keeps the ref's own frame and any other
-- swings it without rolling it
const function upTo(direction: Vector3): CFrame
  const length = direction.Magnitude

  if not (length > TINY) then
    return CFrame.identity
  end

  const unit = direction / length
  const axis = Vector3.new(unit.Z, 0, -unit.X)

  if unit.Y < -1 + TINY then
    return HALF_TURN
  end

  if axis.Magnitude < TINY then
    return CFrame.identity
  end

  return CFrame.fromAxisAngle(axis.Unit, math.acos(math.clamp(unit.Y, -1, 1)))
end

-- false while Shape is None, which leaves every bolt starting at the ref
function emission.shaped(attrs: any): boolean
  return bezier_common.SHAPES[attrs.Shape] ~= nil
end

-- the seed a bolt draws its starts from, taken from the emit's generator only for a shape, so a lightning with none
-- draws what it always did
function emission.seed(attrs: any, random: Random): number?
  if not emission.shaped(attrs) then
    return nil
  end

  return random:NextInteger(1, SEED_MAX)
end

-- nil while Shape is None. `random` is the bolt's own generator, which every start of every strike is drawn from
function emission.of(attrs: any, random: Random): Emission?
  const draw = bezier_common.SHAPES[attrs.Shape]

  if draw == nil then
    return nil
  end

  const config = bezier_common.emissionOf(attrs, random)

  return {
    draw = draw,
    options = config.shapeOptions,
    random = random,
    face = config.face,
    aimed = attrs.Target == "Direction",
  }
end

-- one strike's start in the shape laid in the part, host being the part's frame in the ref's space, as a bezier or a
-- mesh lays it. a host of no size starts every bolt at the ref, facing the Direction row's face, since a point has no
-- outside to face
function emission.place(shape: Emission, host: CFrame, size: Vector3): Placement
  const sized = size ~= Vector3.zero
  const draw = if sized then shape.draw else bezier_common.SHAPES.Box
  const at = draw(if sized then host else CFrame.identity, size, shape.options)

  if not shape.aimed then
    return { nudge = at.Position }
  end

  const face = shape.face
  const inward = face == "Inward" or (face == "InAndOut" and shape.random:NextInteger(0, 1) == 1)
  const direction = if inward then -at.LookVector else at.LookVector

  return { lift = CFrame.new(at.Position) * upTo(direction) }
end

function emission.starts(shape: Emission): Starts
  return { shape = shape, strike = 0 }
end

-- the start of a strike, drawn once for every strike since the last asked, so strike k always takes the k-th draw,
-- a hitch that skips strikes included, and a reshape within a strike keeps its start. host answers the part's frame
-- in the ref's space and its size, asked only when a start is drawn
function emission.at(starts: Starts, strike: number, host: () -> (CFrame, Vector3)): Placement?
  if strike <= starts.strike then
    return starts.placed
  end

  const frame, size = host()

  for _ = starts.strike + 1, strike do
    starts.placed = emission.place(starts.shape, frame, size)
  end

  starts.strike = strike

  return starts.placed
end

-- the frame a bolt is fit from: the ref's, turned and moved by the strike's lift, then moved by shift
function emission.frame(ref: CFrame, placed: Placement?, shift: Vector3): CFrame
  const lift = if placed then placed.lift else nil
  const base = if lift then ref * lift else ref

  return if shift == Vector3.zero then base else base * CFrame.new(shift)
end

-- the StartOffset a frame moves the start by, with the strike's start under End and Ground
function emission.shift(offset: Vector3, placed: Placement?): Vector3
  const nudge = if placed then placed.nudge else nil

  return if nudge then offset + nudge else offset
end

return emission
