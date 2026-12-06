local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local particle_motion = require("@mod/particle_motion")

local turns_common = require("@mod/common/turns")
local aging_common = require("@mod/common/aging")
local particle_cell_common = require("@mod/common/particle_cell")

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

  -- the flipbook's framerate it drew, and the cell it starts on or keeps
  framerate: number,
  start: number,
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

  -- elapsed jumps to `seconds`, the births counted as a steady Rate would
  -- have made them by then, and nothing is drawn
  skip: (seconds: number) -> (),

  -- every particle alive now put in the air at its age, held still. the
  -- copies are made hidden and revealed in place of the last show's on a
  -- later render step, a flipbook copy run to its cell then
  show: () -> (),

  -- whether the last show is on screen
  ready: () -> boolean,

  -- every copy kept from sight while `hidden`, its show revealed as ever
  -- but drawn only once it is not, so a host can show it in the frame it
  -- lets go of what stood before
  hide: (hidden: boolean) -> (),

  -- called once a show is revealed
  revealed: (() -> ())?,

  -- whether a show is owed, which its host sets: while any emitter owes one,
  -- the copies of those let go stay up
  due: boolean,

  -- the TimeScale what was shown runs at. above 0 a flipbook's particles are
  -- handed over, each drawn again at its cell every frame until it dies; at
  -- 0 each stands where its copy on screen does
  run: (timeScale: number) -> (),

  release: () -> (),
}

-- `clear` is the Transparency a hidden copy is revealed with, `flip`
-- whether it is steered to a flipbook cell, and `birth` the particle it draws
type Copy = {
  point: Attachment,
  emitter: ParticleEmitter,
  clear: NumberSequence?,
  flip: boolean,
  birth: Birth?,
}

-- a flipbook particle in the air as play started, which no copy can run on
-- with its cell: the copy drawing it on screen, the ones on their way to
-- take its place, and the turn of the reveal step it was last emitted on
type Handover = {
  birth: Birth,
  shown: Copy?,
  emitted: Copy?,
  born: Copy?,
  thawed: Copy?,
  served: number,
}

-- what every copy of one show, or of one frame of a handover, reads off the
-- emitter: where it hangs, what moves it, its sequences and its flipbook
type Scene = {
  mount: Instance,
  carrier: CFrame,
  drag: number,
  pull: vector,
  wind: vector,
  sizes: { aging_common.Point },
  clears: { aging_common.Point },
  squashes: { aging_common.Point },
  tints: { aging_common.Point },
  flatSize: NumberSequence?,
  flatClear: NumberSequence?,
  flatSquash: NumberSequence?,
  flatTint: ColorSequence?,
  cells: number,
  mode: EnumItem,
  blend: boolean,
}

type Terms = {
  locked: boolean,
  origin: CFrame,
  size: Vector3,
  config: particle_motion.Config,
  lifetime: NumberRange,
  speed: NumberRange,
  rotation: NumberRange,
  spin: NumberRange,
  cells: number,
  mode: EnumItem,
  framerate: NumberRange,
  startRandom: boolean,
}

-- the properties a copy takes from its emitter as they stand, read once a show
const LOOK = {
  "Brightness",
  "LightEmission",
  "LightInfluence",
  "TextureContent",
  "ZOffset",
  "Orientation",
  "WindAffectsDrag",
  "Acceleration",
  "Drag",
  "FlipbookLayout",
  "FlipbookSizeX",
  "FlipbookSizeY",
  "FlipbookBlendFrames",
}

const HIDDEN = NumberSequence.new(1)

-- the name a load binds its reveal under, one per load so two copies of the
-- module never share it
const REVEAL_NAME = `VFXForgeReveal_{string.format("%x", math.random(0, 0x7fffffff))}`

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

-- the fewest frames from the one a show is made in to the one it is drawn
-- in. in the editor every bound render step runs before RenderStepped, where
-- the scheduler makes a show, so it is emitted on the next frame's reveal
-- step, left a frame to be born, run to its cell hidden on the one after and
-- revealed on the next (measured 2026-12-06). a show whose thaw is not
-- trusted takes longer, up to REVEAL_FRAMES_MOST
rebirth.REVEAL_FRAMES = 4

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

-- a copy let go: cleared and kept for the next emitter to take, or destroyed
-- past the spares kept or once its holder went
const function free(copy: Copy)
  copy.emitter.LocalTransparencyModifier = 0
  copy.clear = nil
  copy.flip = false
  copy.birth = nil

  if #FREE < MAX_FREE and copy.point.Parent ~= nil then
    copy.emitter:Clear()
    copy.emitter.TimeScale = 0
    copy.point.Parent = holderOf()
    table.insert(FREE, copy)
  else
    MADE[copy] = nil
    copy.point:Destroy()
  end
end

-- every emitter alive, by what it answers the reveal step: `stage` takes
-- its step, answering whether it has more to take, `unseen` is whether what
-- it should show is not on screen yet, `drop` gives up every show on its
-- way, `hand` emits the next copy of each particle it hands over, the
-- longest waiting first, until os.clock passes `deadline` on reveal step
-- `turn`, `quit` gives up the handover and every show, clearing every copy
-- they hold, and `served` is the turn it was last handed some of the budget
type State = {
  stage: (deltaTime: number, frame: number?) -> boolean,
  unseen: () -> boolean,
  drop: () -> (),
  hand: (deadline: number, turn: number) -> (),
  quit: () -> (),
  served: number,
}

const STATES: { [State]: true } = {}

-- the emitters with a show or a thaw under way, which the reveal step serves
-- and which hold its binding, with the copies lingering
const QUEUE: { [State]: true } = {}

-- the copies of emitters let go while what replaces them was not on screen
-- yet, by the emitter's full name, left up until an emitter of that name
-- reveals a show (a scrub back fires its effects again as fresh copies,
-- under the same names), and the frames each has been
const LINGER: { { key: string, copies: { Copy }, frames: number } } = {}

-- how much longer one of the two frames around a thaw may run than the
-- other before the thaw is not trusted. the engine runs a particle over a
-- step of its own, not the frame's: a frame before the thaw or the thaw's
-- own frame running long left a copy aimed at cell 15 at cell 0 to 2, where
-- frames within this of each other always landed (measured 2026-12-06)
const IRREGULAR = 1.25

-- the times in a row a show whose thaw was not trusted is emitted again or
-- given up for a newer one, past which it is revealed as it landed
const MAX_RETRIES = 3

-- the most frames a show takes to be drawn: each thaw not trusted emits it
-- again, which takes three frames more
rebirth.REVEAL_FRAMES_MOST = rebirth.REVEAL_FRAMES + 3 * MAX_RETRIES

-- the most frames a let go emitter's copies linger, which is only a bound:
-- they go as soon as a show of their name is drawn. a show made the frame
-- after the release is drawn REVEAL_FRAMES_MOST later at most, and one frame
-- spares it
const MAX_LINGER = rebirth.REVEAL_FRAMES_MOST + 2

-- the seconds a frame's handover may take to emit its copies. past them, the
-- particles not reached keep the copy they show for that frame, and lead on
-- the next
const HANDOVER_BUDGET = 0.002

-- the frames from the one a handover's copy is emitted in to the one it is
-- drawn in: born on the next, run to its cell hidden on the one after and
-- revealed on the third
const HANDOVER_LEAD = 3

-- the emitters handing particles over, served each reveal step the longest
-- waiting first, so one that takes the whole budget leaves the next to the
-- others; and the emitters, the turns they were last served on and the
-- order of one step
const HANDING: { State } = {}
const SERVING: { State } = {}
const WAITS: { number } = {}
const ORDER: { number } = {}

-- the reveal steps run, by which the longest waiting is told
local turn = 0

-- whether the reveal step is bound, and the clock it last ran at
local bound = false
local served: number? = nil

const function flush()
  for _, entry in LINGER do
    for _, copy in entry.copies do
      free(copy)
    end
  end

  table.clear(LINGER)
end

-- the copies lingering for an emitter of `key` let go, as it reveals a show
const function replaced(key: string)
  for i, entry in LINGER do
    if entry.key == key then
      for _, copy in entry.copies do
        free(copy)
      end

      table.remove(LINGER, i)

      return
    end
  end
end

const function unseen(): boolean
  for state in STATES do
    if state.unseen() then
      return true
    end
  end

  return false
end

const function unbind()
  if not bound then
    return
  end

  bound = false
  served = nil
  RunService:UnbindFromRenderStep(REVEAL_NAME)
end

-- each show is emitted on a render step, left a step to be born, run to its
-- cell hidden on the next and revealed on the one after, in place of what the
-- emitter, or one of its name let go, showed before. `frame` is the real
-- seconds since the step before
const function serve(deltaTime: number)
  const started = os.clock()
  const frame = if served ~= nil then started - served else nil

  served = started

  for state in QUEUE do
    const ok, busy = pcall(state.stage, deltaTime, frame)

    if not ok then
      pcall(state.quit)
    end

    if not ok or not busy then
      QUEUE[state] = nil
    end
  end

  if #LINGER > 0 then
    if not unseen() then
      flush()
    else
      for i = #LINGER, 1, -1 do
        const entry = LINGER[i]

        entry.frames += 1

        if entry.frames > MAX_LINGER then
          for _, copy in entry.copies do
            free(copy)
          end

          table.remove(LINGER, i)
        end
      end
    end
  end

  if next(QUEUE) == nil and #LINGER == 0 then
    unbind()
  end

  rebirth.spent += os.clock() - started

  -- the handover's emits are play's, not a show's, and spend a budget of
  -- their own
  turn += 1

  if #HANDING == 0 then
    return
  end

  const deadline = os.clock() + HANDOVER_BUDGET

  table.clear(SERVING)
  table.clear(WAITS)

  for i, state in HANDING do
    SERVING[i] = state
    WAITS[i] = state.served
  end

  for _, i in turns_common.order(WAITS, ORDER) do
    if os.clock() >= deadline then
      break
    end

    const state = SERVING[i]

    state.served = turn

    if not pcall(state.hand, deadline, turn) then
      pcall(state.quit)
    end
  end
end

const function bind()
  if bound then
    return
  end

  bound = true
  RunService:BindToRenderStep(REVEAL_NAME, Enum.RenderPriority.First.Value, serve)
end

const function queue(state: State)
  QUEUE[state] = true
  bind()
end

const function enlist(state: State)
  if not table.find(HANDING, state) then
    table.insert(HANDING, state)
  end
end

const function delist(state: State)
  const index = table.find(HANDING, state)

  if index ~= nil then
    table.remove(HANDING, index)
  end
end

const function letGo(state: State)
  STATES[state] = nil
  QUEUE[state] = nil
  delist(state)

  if next(STATES) ~= nil then
    return
  end

  flush()
  unbind()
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

-- whether every particle an emitter makes can be drawn and placed here. a
-- flipbook's cell is worked out from the particle's own draws and steered
-- onto its copy, so every emitter can
function rebirth.predictable(obj: any): boolean
  return typeof(obj) == "Instance" and obj:IsA("ParticleEmitter")
end

-- the particles an emitter makes under a reel, drawn by Forge from `random`
-- rather than by the engine, so it can put them in the air at any age: each is
-- emitted again from a copy of the emitter of its own, its sequences from the
-- share of its life it has lived on, at the place and velocity it would have
-- then, the engine reading every property of a particle's emitter as it
-- spawns, so one emitter places one particle a frame (measured 2026-12-05)
function rebirth.new(obj: ParticleEmitter, random: Random, keyed: number?): Ages
  const births: { Birth } = {}
  const copies: { Copy } = {}
  const ticked: { number } = {}

  -- every copy is in one of these: on screen, run to its cell hidden and
  -- waiting for its reveal, born and waiting to be run, emitted and waiting
  -- to be born, placed and waiting to be emitted, or cleared and free for
  -- the next show. a drag places a show every frame, so only a show not
  -- emitted yet gives way to a newer one, which would otherwise starve the
  -- reveal, and one whose thaw is not trusted when a newer one is on its way
  local shown: { Copy } = {}
  local thawed: { Copy }? = nil
  local born: { Copy }? = nil
  local emitted: { Copy }? = nil
  local placed: { Copy }? = nil
  const spare: { Copy } = {}

  -- whether every copy is kept from sight by its host (hide)
  local hiding = false

  -- the real seconds of the frame before the thaw, and the thaws in a row
  -- not trusted
  local before: number? = nil
  local retries = 0

  -- the flipbook particles play took over from a show, youngest first, each
  -- drawn on by a fresh copy every frame until it dies; the engine seconds
  -- they have run as this frame draws them, the TimeScale they run at, the
  -- render step's last delta, and where they stood once play paused, which
  -- play runs on from unless a show came since
  const handovers: { Handover } = {}
  const waits: { number } = {}
  const order: { number } = {}
  local played = 0
  local pace = 0
  local stride = 0
  local paused: number? = nil

  -- whether every particle alive was drawn by Forge for a show, rather than
  -- some born in play and drawn by the engine, and the particles a pause
  -- took from the handover, which play hands over again
  local owned = false
  const cut: { Birth } = {}

  -- the same as `before` and `retries`, for the handover's thaws
  local handBefore: number? = nil
  local handRetries = 0

  local carry = 0
  local count = 0
  local held = true

  -- the emitter's full name once it first showed, which a copy of it made
  -- again for a scrub back shares
  local key: string? = nil
  const look: { [string]: any } = {}

  local ages: Ages
  local state: State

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
      cells = particle_cell_common.count(obj.FlipbookLayout, obj.FlipbookSizeX, obj.FlipbookSizeY),
      mode = obj.FlipbookMode,
      framerate = obj.FlipbookFramerate,
      startRandom = obj.FlipbookStartRandom,
    }
  end

  const function draw(terms: Terms, born: number)
    count += 1

    -- with a key, birth number `count` draws from its own Random
    const random = if keyed ~= nil then aging_common.keyed(keyed, count) else random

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

    -- drawn only for a flipbook, so a plain emitter's draws stay as they were
    local framerate = 0
    local start = 0

    if terms.cells > 1 then
      framerate = random:NextNumber(terms.framerate.Min, terms.framerate.Max)

      if
        terms.mode == Enum.ParticleFlipbookMode.Random
        or (terms.mode == Enum.ParticleFlipbookMode.Loop and terms.startRandom)
      then
        start = random:NextInteger(0, terms.cells - 1)
      end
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
      framerate = framerate,
      start = start,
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
    const own = table.remove(spare)

    if own ~= nil then
      own.emitter.LocalTransparencyModifier = if hiding then 1 else 0

      return own
    end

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

      copy = { point = point, emitter = emitter, clear = nil, flip = false }
      MADE[copy :: Copy] = true
    end

    const emitter = (copy :: Copy).emitter

    emitter.Name = obj.Name
    emitter.LockedToPart = obj.LockedToPart
    emitter.TimeScale = 0
    emitter.FlipbookMode = Enum.ParticleFlipbookMode.Loop
    emitter.FlipbookStartRandom = false
    emitter.LocalTransparencyModifier = if hiding then 1 else 0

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

  -- a copy cleared and free for the next show
  const function spendOne(copy: Copy)
    copy.emitter:Clear()
    copy.emitter.TimeScale = 0
    copy.clear = nil
    copy.flip = false
    copy.birth = nil
    table.insert(spare, copy)
  end

  -- a set's copies cleared and free for the next show
  const function spend(set: { Copy })
    for _, copy in set do
      spendOne(copy)
    end

    table.clear(set)
  end

  -- the copies on their way to draw a handed over particle given up
  const function spendHandover(entry: Handover)
    if entry.emitted ~= nil then
      spendOne(entry.emitted)
    end

    if entry.born ~= nil then
      spendOne(entry.born)
    end

    if entry.thawed ~= nil then
      spendOne(entry.thawed)
    end

    entry.emitted = nil
    entry.born = nil
    entry.thawed = nil
  end

  -- the handover ended where it stands: each particle held still at the
  -- copy it shows, which the next show replaces, and played on from there
  -- if play goes on first, one with no copy up yet among them
  const function stopHandover()
    if #handovers == 0 then
      return
    end

    paused = played
    table.clear(cut)

    for _, entry in handovers do
      spendHandover(entry)
      table.insert(cut, entry.birth)

      const copy = entry.shown

      if copy ~= nil then
        copy.emitter.TimeScale = 0
        table.insert(shown, copy)
      end
    end

    table.clear(handovers)
    delist(state)
  end

  -- the handover given up with every copy it holds cleared, as a step of it
  -- failed: held still, they would stand frozen while play runs
  const function quitHandover()
    for _, entry in handovers do
      spendHandover(entry)

      if entry.shown ~= nil then
        spendOne(entry.shown)
      end
    end

    table.clear(handovers)
    table.clear(cut)
    paused = nil
    delist(state)
  end

  -- every show on its way given up
  const function drop()
    stopHandover()

    for _, set in { placed, emitted, born, thawed } do
      spend(set)
    end

    placed = nil
    emitted = nil
    born = nil
    thawed = nil
    retries = 0
  end

  -- whether a thaw ran over frames the engine stepped as the reveal step
  -- reckoned: the frame before it and its own about as long
  const function trusted(prior: number?, during: number?): boolean
    if prior == nil or during == nil or prior <= 0 or during <= 0 then
      return true
    end

    return math.max(prior, during) / math.min(prior, during) <= IRREGULAR
  end

  -- one render step of a handover, as a show's: each copy run to its cell
  -- last step is held there and, if the thaw is trusted, takes its
  -- particle's place on screen, else the particle keeps the copy it shows
  -- for a frame more; a particle whose life is over goes; copies born by now
  -- are run AGE on hidden; and copies emitted last step are born
  const function handStep(deltaTime: number, frame: number?)
    local thawing = false

    for _, entry in handovers do
      const copy = entry.thawed

      if copy ~= nil then
        copy.emitter.TimeScale = 0
        thawing = true
      end
    end

    if thawing then
      const good = trusted(handBefore, frame) or handRetries >= MAX_RETRIES

      handRetries = if good then 0 else handRetries + 1

      for _, entry in handovers do
        const copy = entry.thawed

        if copy == nil then
          continue
        end

        entry.thawed = nil

        if not good then
          spendOne(copy)

          continue
        end

        if entry.shown ~= nil then
          spendOne(entry.shown)
        end

        copy.emitter.Transparency = copy.clear or HIDDEN
        entry.shown = copy
      end
    end

    played += deltaTime * pace
    stride = deltaTime

    local kept = 0

    for i = 1, #handovers do
      const entry = handovers[i]

      if played - entry.birth.born < entry.birth.life then
        kept += 1
        handovers[kept] = entry
      else
        spendHandover(entry)

        if entry.shown ~= nil then
          spendOne(entry.shown)
        end
      end
    end

    for i = #handovers, kept + 1, -1 do
      handovers[i] = nil
    end

    if kept == 0 then
      paused = nil
      delist(state)

      return
    end

    const thaw = if deltaTime > 0 then math.min(particle_cell_common.AGE / deltaTime, 1) else 1

    for _, entry in handovers do
      const copy = entry.born

      if copy ~= nil then
        copy.emitter.TimeScale = thaw
        entry.thawed = copy
      end

      entry.born = entry.emitted
      entry.emitted = nil
    end

    handBefore = frame
  end

  -- one render step of a show: copies run to their cell last step are held
  -- there and, if their thaw is trusted, take their place on screen; copies
  -- born by now are run AGE on, still hidden; copies emitted last step are
  -- born; and copies placed since are emitted. a copy is emitted still and
  -- left a whole step before it is run: one emitted now and then is born
  -- only in the next step's run, part way through it, and short of its cell
  const function stage(deltaTime: number, frame: number?): boolean
    local again: { Copy }? = nil
    local ready: { Copy }? = nil
    const checked = thawed

    if checked ~= nil then
      local flips = false

      for _, copy in checked do
        if copy.flip then
          copy.emitter.TimeScale = 0
          flips = true
        end
      end

      thawed = nil

      if not flips or trusted(before, frame) or retries >= MAX_RETRIES then
        retries = 0
        ready = checked
      else
        retries += 1

        -- a newer show is on its way, else this one is emitted again
        if placed ~= nil or emitted ~= nil or born ~= nil then
          spend(checked)
        else
          again = checked
        end
      end
    end

    if ready ~= nil then
      spend(shown)

      for _, copy in ready do
        copy.emitter.Transparency = copy.clear or HIDDEN
      end

      shown = ready

      if key ~= nil and #LINGER > 0 then
        replaced(key)
      end
    end

    const run = born

    if run ~= nil then
      const thaw = if deltaTime > 0 then math.min(particle_cell_common.AGE / deltaTime, 1) else 1

      for _, copy in run do
        if copy.flip then
          copy.emitter.TimeScale = thaw
        end
      end

      before = frame
      thawed = run
    end

    born = emitted
    emitted = nil

    const next = placed

    if next ~= nil then
      for _, copy in next do
        copy.emitter:Emit(1)
      end

      emitted = next
      placed = nil
    elseif again ~= nil then
      for _, copy in again do
        copy.emitter:Clear()
        copy.emitter:Emit(1)
      end

      emitted = again
    end

    if ready ~= nil and ages.ready() and ages.revealed ~= nil then
      ages.revealed()
    end

    if #handovers > 0 then
      handStep(deltaTime, frame)
    end

    return thawed ~= nil or born ~= nil or emitted ~= nil or #handovers > 0
  end

  -- what the emitter's copies read off it as it stands, nil where they
  -- cannot be placed
  const function sceneOf(): Scene?
    const parent = obj.Parent

    if parent == nil then
      return nil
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
        return nil
      end
    end

    local acceleration = obj.Acceleration
    local breeze = if obj.WindAffectsDrag then workspace.GlobalWind else Vector3.zero

    -- a locked particle moves in its carrier's frame, its pull and the wind
    -- its drag leans toward with it
    if locked then
      const frame = if parent:IsA("Attachment") then parent.WorldCFrame else (parent :: BasePart).CFrame

      acceleration = frame:VectorToObjectSpace(acceleration)
      breeze = frame:VectorToObjectSpace(breeze)
    end

    const sizes = pointsOf(obj.Size)
    const clears = pointsOf(obj.Transparency)
    const squashes = pointsOf(obj.Squash)
    const tints = colorPointsOf(obj.Color)

    return {
      mount = mount,
      carrier = carrier,
      drag = obj.Drag,
      pull = toVector(acceleration),
      wind = toVector(breeze),
      sizes = sizes,
      clears = clears,
      squashes = squashes,
      tints = tints,
      flatSize = if flat(sizes) then obj.Size else nil,
      flatClear = if flat(clears) then obj.Transparency else nil,
      flatSquash = if flat(squashes) then obj.Squash else nil,
      flatTint = if flat(tints) then obj.Color else nil,
      cells = particle_cell_common.count(obj.FlipbookLayout, obj.FlipbookSizeX, obj.FlipbookSizeY),
      mode = obj.FlipbookMode,
      blend = obj.FlipbookBlendFrames,
    }
  end

  -- a copy put where `birth` is `age` seconds in, as it looks then, hidden
  -- and held still, a flipbook's steered to its cell then
  const function pose(scene: Scene, copy: Copy, birth: Birth, age: number)
    const emitter = copy.emitter
    const position, velocity =
      aging_common.motion(birth.position, birth.velocity, scene.pull, scene.wind, scene.drag, age)
    const speed = vector.magnitude(velocity)
    const share = age / birth.life

    copy.birth = birth

    if copy.point.Parent ~= scene.mount then
      copy.point.Parent = scene.mount
    end

    copy.point.CFrame = scene.carrier * launchFrame(position, directionOf(velocity, speed, birth.velocity))

    emitter.Lifetime = NumberRange.new(math.max(birth.life - age, MIN_LIFE))
    emitter.Speed = NumberRange.new(speed)
    emitter.Rotation = NumberRange.new(birth.rotation + birth.spin * age)
    emitter.RotSpeed = NumberRange.new(birth.spin)

    emitter.Size = scene.flatSize
      or numbers(aging_common.shift(scene.sizes, share, birth.size, blendNumber, distanceNumber), 0, math.huge)
    copy.clear = scene.flatClear
      or numbers(aging_common.shift(scene.clears, share, birth.transparency, blendNumber, distanceNumber), 0, 1)
    emitter.Transparency = HIDDEN
    emitter.Squash = scene.flatSquash
      or numbers(
        aging_common.shift(scene.squashes, share, birth.squash, blendNumber, distanceNumber),
        -math.huge,
        math.huge
      )
    emitter.Color = scene.flatTint or colors(aging_common.shift(scene.tints, share, 0, blendColor, distanceColor))

    if scene.cells > 1 then
      const phase = particle_cell_common.phase(scene.mode, age, birth.life, birth.framerate, scene.cells, birth.start)
      const aim = particle_cell_common.aim(phase, scene.blend)

      copy.flip = true
      emitter.FlipbookFramerate = NumberRange.new(particle_cell_common.framerate(aim))
    end

    emitter.TimeScale = 0
  end

  -- the copies of every particle alive now, hidden, into `set`
  const function fill(set: { Copy })
    const now = ages.elapsed

    ages.shown = now

    if key == nil and obj.Parent ~= nil then
      key = obj:GetFullName()
    end

    if #births == 0 then
      return
    end

    const scene = sceneOf()

    if scene == nil then
      return
    end

    for _, birth in births do
      const age = now - birth.born

      if age < 0 or age >= birth.life then
        continue
      end

      const copy = make()

      table.insert(set, copy)
      pose(scene, copy, birth, age)
    end
  end

  -- the next copy of every particle handed over, emitted hidden at the age
  -- it is drawn at HANDOVER_LEAD frames on, the last frame's delta taken
  -- for each of them. the longest waiting go first, the youngest of those
  -- first, so past the budget each waits its turn and none waits for good
  const function hand(deadline: number, now: number)
    if #handovers == 0 then
      return
    end

    const scene = sceneOf()

    if scene == nil then
      return
    end

    dress()

    const ahead = played + HANDOVER_LEAD * stride * pace

    table.clear(waits)

    for i, entry in handovers do
      waits[i] = entry.served
    end

    for _, i in turns_common.order(waits, order) do
      const entry = handovers[i]

      if entry.emitted ~= nil then
        continue
      end

      const age = ahead - entry.birth.born

      if age >= entry.birth.life then
        continue
      end

      if os.clock() >= deadline then
        return
      end

      const copy = make()

      pose(scene, copy, entry.birth, age)
      copy.emitter:Emit(1)
      entry.emitted = copy
      entry.served = now
    end
  end

  const function handTo(birth: Birth, copy: Copy?)
    table.insert(handovers, {
      birth = birth,
      shown = copy,
      emitted = nil,
      born = nil,
      thawed = nil,
      served = 0,
    })
  end

  -- play takes over the flipbook particles, which no copy can run on with
  -- its cell, from where they stand or from where a pause left them: since
  -- a show every one alive, its copy on screen kept until the first one
  -- handed over takes its place, else the ones the pause took from the
  -- handover, the rest being the engine's
  const function handOver()
    const start = paused or ages.elapsed
    const mine: { [Birth]: Copy } = {}
    local kept = 0

    paused = nil

    for i = 1, #shown do
      const copy = shown[i]

      if not copy.flip then
        kept += 1
        shown[kept] = copy
      elseif copy.birth ~= nil then
        mine[copy.birth] = copy
      else
        spendOne(copy)
      end
    end

    for i = #shown, kept + 1, -1 do
      shown[i] = nil
    end

    if owned and particle_cell_common.count(obj.FlipbookLayout, obj.FlipbookSizeX, obj.FlipbookSizeY) > 1 then
      for _, birth in births do
        const age = start - birth.born

        if age >= 0 and age < birth.life then
          handTo(birth, mine[birth])
          mine[birth] = nil
        end
      end
    else
      for _, birth in cut do
        if start - birth.born < birth.life then
          handTo(birth, mine[birth])
          mine[birth] = nil
        end
      end
    end

    for _, copy in mine do
      spendOne(copy)
    end

    owned = false
    table.clear(cut)

    if #handovers == 0 then
      return
    end

    table.sort(handovers, function(a: Handover, b: Handover)
      return a.birth.born > b.birth.born
    end)

    played = start
    stride = 0
    handBefore = nil
    handRetries = 0

    enlist(state)
    queue(state)
  end

  state = {
    stage = stage,

    unseen = function()
      return ages.due or placed ~= nil or emitted ~= nil or born ~= nil or thawed ~= nil
    end,

    drop = drop,
    hand = hand,

    quit = function()
      quitHandover()
      drop()
    end,

    served = 0,
  }

  const function place()
    stopHandover()
    paused = nil
    owned = true
    table.clear(cut)

    prune()
    dress()

    -- a show not emitted yet gives way to this one. every emit waits for
    -- the reveal step: one made in the render steps after it was now and
    -- then not aged by the next step's run, and drawn at its first cell
    -- (measured 2026-12-06 on a scrub back: an impact aimed at its last
    -- cell shown as its full burst for a frame)
    const set: { Copy } = placed or {}

    spend(set)
    placed = set

    fill(set)
    queue(state)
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

    skip = function(seconds: number)
      ages.elapsed = seconds
      count, carry = aging_common.skip(obj.Rate, seconds)
    end,

    show = function()
      const started = os.clock()

      place()
      rebirth.spent += os.clock() - started
    end,

    ready = function()
      return placed == nil and emitted == nil and born == nil and thawed == nil
    end,

    revealed = nil,
    due = false,

    hide = function(hidden: boolean)
      hiding = hidden

      for _, copy in copies do
        copy.emitter.LocalTransparencyModifier = if hidden then 1 else 0
      end
    end,

    -- a flipbook copy carries a framerate made to steer it, so it never runs
    -- on: live, its particle is handed over, drawn again at its cell every
    -- frame until it dies, while the engine's own particles take over from
    -- there. stopped, each stands where its copy on screen does
    run = function(timeScale: number)
      if timeScale <= 0 then
        stopHandover()
      elseif #handovers == 0 then
        drop()
        handOver()
      end

      pace = timeScale

      for _, copy in shown do
        if not copy.flip then
          copy.emitter.TimeScale = timeScale
        end
      end
    end,

    -- what is on screen lingers while what replaces it is not, so a scrub
    -- back that starts its effects again shows no empty frame between
    release = function()
      if held then
        held = false
        letGo(state)
      end

      drop()

      local kept: { [Copy]: true }? = nil

      if key ~= nil and #shown > 0 and next(STATES) ~= nil and unseen() then
        const lingering = table.clone(shown)
        const keep: { [Copy]: true } = {}

        for _, copy in lingering do
          copy.emitter.TimeScale = 0
          keep[copy] = true
        end

        kept = keep
        table.insert(LINGER, { key = key :: string, copies = lingering, frames = 0 })
        bind()
      end

      for _, copy in copies do
        if kept == nil or not kept[copy] then
          free(copy)
        end
      end

      table.clear(copies)
      table.clear(births)
      table.clear(shown)
      table.clear(spare)
      table.clear(cut)
    end,
  }

  STATES[state] = true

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
  table.clear(LINGER)

  table.clear(STATES)
  table.clear(QUEUE)
  table.clear(HANDING)
  unbind()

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
