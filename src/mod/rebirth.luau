local CollectionService = game:GetService("CollectionService")

local particle_motion = require("@mod/particle_motion")

local aging_common = require("@mod/common/aging")

-- one particle as drawn at its birth, `born` on the emitter's own engine
-- clock. `position` and `velocity` are in the world, or in the frame of the
-- carrier it is locked to; `size`, `transparency` and `squash` are its
-- envelope draws
export type Birth = {
  born: number,
  life: number,
  position: vector,
  velocity: vector,
  rotation: number,
  spin: number,
  size: number,
  transparency: number,
  squash: number,
}

export type Ages = {
  -- the engine seconds the emitter has run since it joined, and the time last
  -- shown, nil while nothing is
  elapsed: number,
  shown: number?,

  births: { Birth },

  -- particles drawn now, `count` of them
  burst: (count: number) -> (),

  -- `dt` engine seconds run, with what the emitter's Rate makes over them
  -- drawn while it is enabled
  flow: (dt: number) -> (),

  -- every particle alive now put in the air at its age, held still
  show: () -> (),

  -- the TimeScale what was shown runs at
  run: (timeScale: number) -> (),

  release: () -> (),
}

type Copy = { point: Attachment, emitter: ParticleEmitter }

type Terms = {
  locked: boolean,
  origin: CFrame,
  size: Vector3,
  config: particle_motion.Config,
  lifetime: NumberRange,
  speed: NumberRange,
  rotation: NumberRange,
  spin: NumberRange,
}

-- the properties a copy takes from its emitter as they stand, read once a show
const LOOK = {
  "Brightness",
  "LightEmission",
  "LightInfluence",
  "Texture",
  "ZOffset",
  "Orientation",
  "WindAffectsDrag",
  "Acceleration",
  "Drag",
}

-- the most particles one emitter keeps drawn, past which a burst or a flow
-- draws no more
const MAX_BIRTHS = 2000

-- the shortest life a copy is given, so one about to die still shows
const MIN_LIFE = 1e-3

-- a speed below this has no direction of its own
const STILL = 1e-6

-- the most spare copies kept for the next emitter to take
const MAX_FREE = 1000

-- the name and tag of every copy's attachment and of the holder
const AGED = "VFXForgeAged"

local rebirth = {}

-- the seconds shows have taken since a host last read and zeroed it, which a
-- host running its own work under a budget takes off the frame's share
rebirth.spent = 0

-- the part every copy that is not locked to its carrier is placed under
local holder: BasePart? = nil

-- copies a released emitter let go, cleared and under the holder
const FREE: { Copy } = {}

-- every copy made and not destroyed, so a stop takes away the ones a carrier
-- holds too
const MADE: { [Copy]: true } = {}

local function holderOf(): BasePart
  local part = holder

  if part ~= nil and part.Parent == workspace.Terrain then
    return part
  end

  part = Instance.new("Part")
  part.Name = AGED
  part.Archivable = false
  part.Locked = true
  part.Anchored = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.CastShadow = false
  part.Transparency = 1
  part.Size = Vector3.zero
  part.CFrame = CFrame.identity
  part:AddTag(AGED)
  part.Parent = workspace.Terrain

  holder = part

  return part
end

const function blendNumber(a: number, b: number, t: number): number
  return a + (b - a) * t
end

const function distanceNumber(a: number, b: number): number
  return math.abs(a - b)
end

const function blendColor(a: Color3, b: Color3, t: number): Color3
  return a:Lerp(b, t)
end

const function distanceColor(a: Color3, b: Color3): number
  return math.max(math.abs(a.R - b.R), math.abs(a.G - b.G), math.abs(a.B - b.B))
end

const function pointsOf(sequence: NumberSequence): { aging_common.Point }
  const points = {}

  for i, key in sequence.Keypoints do
    points[i] = { time = key.Time, value = key.Value, envelope = key.Envelope }
  end

  return points
end

const function colorPointsOf(sequence: ColorSequence): { aging_common.Point }
  const points = {}

  for i, key in sequence.Keypoints do
    points[i] = { time = key.Time, value = key.Value, envelope = 0 }
  end

  return points
end

-- a sequence nothing in a particle's life or its draws can change
const function flat(points: { aging_common.Point }): boolean
  const first = points[1].value

  for _, point in points do
    if point.value ~= first or point.envelope ~= 0 then
      return false
    end
  end

  return true
end

const function numbers(points: { aging_common.Point }, low: number, high: number): NumberSequence
  const keys = table.create(#points)

  for i, point in points do
    keys[i] = NumberSequenceKeypoint.new(point.time, math.clamp(point.value, low, high))
  end

  return NumberSequence.new(keys)
end

const function colors(points: { aging_common.Point }): ColorSequence
  const keys = table.create(#points)

  for i, point in points do
    keys[i] = ColorSequenceKeypoint.new(point.time, point.value)
  end

  return ColorSequence.new(keys)
end

-- a frame at `position` whose up runs along `direction`, which an emitter
-- with no spread launches along from an attachment
const function launchFrame(position: vector, direction: vector): CFrame
  const up = Vector3.new(direction.x, direction.y, direction.z)
  const side = if math.abs(up.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis
  const right = up:Cross(side).Unit

  return CFrame.fromMatrix(Vector3.new(position.x, position.y, position.z), right, up)
end

const function toVector(v: Vector3): vector
  return vector.create(v.X, v.Y, v.Z)
end

-- the way a particle moves, else the way it set off, else up
const function directionOf(velocity: vector, speed: number, launched: vector): vector
  if speed > STILL then
    return velocity / speed
  end

  const length = vector.magnitude(launched)

  return if length > STILL then launched / length else vector.create(0, 1, 0)
end

-- whether every particle an emitter makes can be drawn and placed here: a 3D
-- emitter with no flipbook. one that starts each particle at its first frame
-- cannot be picked up partway through a life, and the engine draws a Random
-- or StartRandom one's frame afresh at every Emit, so a particle shown again
-- each frame of a drag would flicker through cells
function rebirth.predictable(obj: any): boolean
  if typeof(obj) ~= "Instance" or not obj:IsA("ParticleEmitter") then
    return false
  end

  return obj.FlipbookLayout == Enum.ParticleFlipbookLayout.None
end

-- the particles an emitter makes under a reel, drawn by Forge from `random`
-- rather than by the engine, so it can put them in the air at any age: each is
-- emitted again from a copy of the emitter of its own, its sequences from the
-- share of its life it has lived on, at the place and velocity it would have
-- then, the engine reading every property of a particle's emitter as it
-- spawns, so one emitter places one particle a frame (measured 2026-12-05)
function rebirth.new(obj: ParticleEmitter, random: Random): Ages
  const births: { Birth } = {}
  const copies: { Copy } = {}
  const ticked: { number } = {}

  -- the copies the last show put a particle in, and the look they wear
  local used = 0
  local carry = 0
  const look: { [string]: any } = {}

  local ages: Ages

  -- what a birth reads off the emitter, once for every particle it draws now
  const function termsOf(): Terms?
    const parent = obj.Parent

    if parent == nil then
      return nil
    end

    local origin: CFrame
    local size: Vector3

    if parent:IsA("Attachment") then
      origin, size = parent.WorldCFrame, Vector3.zero
    elseif parent:IsA("BasePart") then
      origin, size = parent.CFrame, parent.Size
    else
      return nil
    end

    const locked = obj.LockedToPart
    const spread = obj.SpreadAngle

    return {
      locked = locked,
      origin = if locked then CFrame.identity else origin,
      size = size,
      config = {
        shape = obj.Shape.Name,
        surface = obj.ShapeStyle == Enum.ParticleEmitterShapeStyle.Surface,
        partial = obj.ShapePartial,
        normal = obj.EmissionDirection,
        face = obj.ShapeInOut.Name,
        spread = vector.create(spread.X, spread.Y, 0),
      },
      lifetime = obj.Lifetime,
      speed = obj.Speed,
      rotation = obj.Rotation,
      spin = obj.RotSpeed,
    }
  end

  const function draw(terms: Terms, born: number)
    if #births >= MAX_BIRTHS then
      return
    end

    const life = random:NextNumber(terms.lifetime.Min, terms.lifetime.Max)
    const speed = random:NextNumber(terms.speed.Min, terms.speed.Max)
    const spawn = particle_motion.spawn(terms.origin, terms.size, terms.config, random)
    const rotation = random:NextNumber(terms.rotation.Min, terms.rotation.Max)
    const spin = random:NextNumber(terms.spin.Min, terms.spin.Max)

    if life <= 0 then
      return
    end

    table.insert(births, {
      born = born,
      life = life,
      position = toVector(spawn.Position),
      velocity = toVector(spawn.LookVector) * speed,
      rotation = rotation,
      spin = spin,
      size = random:NextNumber(-1, 1),
      transparency = random:NextNumber(-1, 1),
      squash = random:NextNumber(-1, 1),
    })
  end

  const function prune()
    const now = ages.elapsed
    local kept = 0

    for i = 1, #births do
      const birth = births[i]

      if now - birth.born < birth.life then
        kept += 1
        births[kept] = birth
      end
    end

    for i = #births, kept + 1, -1 do
      births[i] = nil
    end
  end

  const function make(): Copy
    local copy = table.remove(FREE)

    -- a spare whose holder was destroyed went with it
    while copy ~= nil and copy.point.Parent == nil do
      copy = table.remove(FREE)
    end

    if copy == nil then
      const point = Instance.new("Attachment")
      const emitter = Instance.new("ParticleEmitter")

      point.Name = AGED
      point.Archivable = false
      point:AddTag(AGED)

      emitter.Archivable = false
      emitter.Enabled = false
      emitter.Rate = 0
      emitter.SpreadAngle = Vector2.zero
      emitter.EmissionDirection = Enum.NormalId.Top
      emitter.VelocityInheritance = 0
      emitter.Parent = point

      copy = { point = point, emitter = emitter }
      MADE[copy :: Copy] = true
    end

    const emitter = (copy :: Copy).emitter

    emitter.Name = obj.Name
    emitter.LockedToPart = obj.LockedToPart
    emitter.TimeScale = 0

    for name, value in look do
      (emitter :: any)[name] = value
    end

    table.insert(copies, copy :: Copy)

    return copy :: Copy
  end

  -- the look as the emitter wears it now, onto every copy when it changed
  const function dress()
    local changed = false

    for _, name in LOOK do
      const value = (obj :: any)[name]

      if look[name] ~= value then
        look[name] = value
        changed = true
      end
    end

    if not changed then
      return
    end

    for _, copy in copies do
      for name, value in look do
        (copy.emitter :: any)[name] = value
      end
    end
  end

  const function clearCopies()
    for i = 1, used do
      copies[i].emitter:Clear()
    end

    used = 0
  end

  const function place()
    prune()
    dress()
    clearCopies()

    const now = ages.elapsed

    ages.shown = now

    if #births == 0 then
      return
    end

    const parent = obj.Parent

    if parent == nil then
      return
    end

    const locked = obj.LockedToPart

    -- a locked particle rides its carrier, so its copy hangs off the part
    -- under the carrier where the carrier puts it
    local mount: Instance = holderOf()
    local carrier = CFrame.identity

    if locked then
      if parent:IsA("Attachment") and parent.Parent ~= nil and parent.Parent:IsA("BasePart") then
        mount = parent.Parent
        carrier = parent.CFrame
      elseif parent:IsA("BasePart") then
        mount = parent
      else
        return
      end
    end

    const drag = obj.Drag
    local acceleration = obj.Acceleration
    local breeze = if obj.WindAffectsDrag then workspace.GlobalWind else Vector3.zero

    -- a locked particle moves in its carrier's frame, its pull and the wind
    -- its drag leans toward with it
    if locked then
      const frame = if parent:IsA("Attachment") then parent.WorldCFrame else (parent :: BasePart).CFrame

      acceleration = frame:VectorToObjectSpace(acceleration)
      breeze = frame:VectorToObjectSpace(breeze)
    end

    const pull = toVector(acceleration)
    const wind = toVector(breeze)

    const sizes = pointsOf(obj.Size)
    const clears = pointsOf(obj.Transparency)
    const squashes = pointsOf(obj.Squash)
    const tints = colorPointsOf(obj.Color)

    const flatSize = if flat(sizes) then obj.Size else nil
    const flatClear = if flat(clears) then obj.Transparency else nil
    const flatSquash = if flat(squashes) then obj.Squash else nil
    const flatTint = if flat(tints) then obj.Color else nil

    for _, birth in births do
      const age = now - birth.born

      if age < 0 or age >= birth.life then
        continue
      end

      used += 1

      const copy = copies[used] or make()
      const emitter = copy.emitter
      const position, velocity = aging_common.motion(birth.position, birth.velocity, pull, wind, drag, age)
      const speed = vector.magnitude(velocity)
      const share = age / birth.life

      if copy.point.Parent ~= mount then
        copy.point.Parent = mount
      end

      copy.point.CFrame = carrier * launchFrame(position, directionOf(velocity, speed, birth.velocity))

      emitter.Lifetime = NumberRange.new(math.max(birth.life - age, MIN_LIFE))
      emitter.Speed = NumberRange.new(speed)
      emitter.Rotation = NumberRange.new(birth.rotation + birth.spin * age)
      emitter.RotSpeed = NumberRange.new(birth.spin)

      emitter.Size = flatSize
        or numbers(aging_common.shift(sizes, share, birth.size, blendNumber, distanceNumber), 0, math.huge)
      emitter.Transparency = flatClear
        or numbers(aging_common.shift(clears, share, birth.transparency, blendNumber, distanceNumber), 0, 1)
      emitter.Squash = flatSquash
        or numbers(
          aging_common.shift(squashes, share, birth.squash, blendNumber, distanceNumber),
          -math.huge,
          math.huge
        )
      emitter.Color = flatTint or colors(aging_common.shift(tints, share, 0, blendColor, distanceColor))

      emitter.TimeScale = 0
      emitter:Emit(1)
    end
  end

  ages = {
    elapsed = 0,
    shown = nil,
    births = births,

    burst = function(count: number)
      const terms = termsOf()

      if terms == nil then
        return
      end

      for _ = 1, math.floor(count) do
        draw(terms, ages.elapsed)
      end
    end,

    flow = function(dt: number)
      if dt <= 0 then
        return
      end

      if obj.Enabled then
        carry = aging_common.ticks(carry, obj.Rate, dt, ticked)

        if #ticked > 0 then
          const terms = termsOf()

          if terms ~= nil then
            for _, age in ticked do
              draw(terms, ages.elapsed + dt - age)
            end
          end
        end
      end

      ages.elapsed += dt
      prune()
    end,

    show = function()
      const started = os.clock()

      place()
      rebirth.spent += os.clock() - started
    end,

    run = function(timeScale: number)
      for i = 1, used do
        copies[i].emitter.TimeScale = timeScale
      end
    end,

    release = function()
      for _, copy in copies do
        if #FREE < MAX_FREE and copy.point.Parent ~= nil then
          copy.emitter:Clear()
          copy.point.Parent = holderOf()
          table.insert(FREE, copy)
        else
          MADE[copy] = nil
          copy.point:Destroy()
        end
      end

      table.clear(copies)
      table.clear(births)
      used = 0
    end,
  }

  return ages
end

-- every copy and the holder destroyed, as the module unloads: neither is
-- saved, but each would stand in the session's place for good, a carrier's
-- with particles in the air
function rebirth.stop()
  for copy in MADE do
    copy.point:Destroy()
  end

  table.clear(MADE)
  table.clear(FREE)

  if holder ~= nil then
    holder:Destroy()
    holder = nil
  end
end

-- every copy and holder another load of this module left standing, which a
-- generation that went without stopping leaves frozen in the air: never
-- saved, but drawn for the rest of the session. a holder from a build before
-- the tag is found by its name in Terrain
function rebirth.sweep()
  const ours: { [Instance]: boolean } = {}

  for copy in MADE do
    ours[copy.point] = true
  end

  if holder ~= nil then
    ours[holder] = true
  end

  const found = CollectionService:GetTagged(AGED)

  for _, child in workspace.Terrain:GetChildren() do
    if child.Name == AGED then
      table.insert(found, child)
    end
  end

  for _, each in found do
    if not ours[each] and not each.Archivable then
      pcall(each.Destroy, each)
    end
  end
end

return rebirth
