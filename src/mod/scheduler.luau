local RunService = game:GetService("RunService")

local clock = require("@mod/clock")
local logger = require("@mod/logger")

local GoodSignal = require("@pkg/GoodSignal")

local COMPUTE = { "undo", "wait", "compute" }
local LATE = { "shake", "screen", "follow", "emit" }

-- one suffix per load, so two copies of the module in one place never bind
-- under the same name
local SUFFIX = string.format("%x", math.random(0, 0x7fffffff))

local COMPUTE_NAME = `forge_compute_{SUFFIX}`
local LATE_NAME = `forge_late_{SUFFIX}`

export type Phase = "undo" | "wait" | "compute" | "shake" | "screen" | "follow" | "emit"

export type Handle = {
  Connected: boolean,
  Disconnect: (self: Handle) -> (),
}

type Slot = {
  depths: { number },
  buckets: { [number]: { Step } },
}

type Slots = { [string]: Slot }

type Step = Handle & {
  run: (deltaTime: number) -> (),
  owner: any,
  clock: clock.Clock,
  survives: boolean,
  warned: boolean,

  -- where it was added, and the slots it lives in: the global ones or a
  -- reel's. a step adopted into a reel is moved there, and the list it left
  -- drops it on its next pass
  phase: Phase,
  depth: number,
  home: Slots,

  -- a step added between global frames, until it has run in the frame
  -- after: the frame its stamp was taken in, and the real seconds after
  -- that frame began
  born: number?,
  lag: number,
}

-- when a step added now counts its first frame from: the frame before it,
-- the real seconds after that frame began, and the two as a reading of
-- `scheduler.now`
export type Stamp = {
  born: number,
  lag: number,
  at: number,
}

-- a frame loop of its own that its caller steps by hand, outside the global
-- frame: every step on its clock, or owned by an effect under it, runs only in
-- its frames, so a sequencer can run an emit forward to any time at once
export type Reel = {
  clock: clock.Clock,

  -- the seconds its frames have stepped so far
  now: number,

  -- whether its caller plays it in real time, as opposed to running it to a
  -- frame it scrubbed to; what the engine times for itself stands still while
  -- it is not
  live: boolean,
  liveChanged: GoodSignal.Signal<boolean>,

  -- what under it is not on screen yet as its frames left it, each by a key
  -- of whoever holds it back: "show" while not yet put in the air at the
  -- time it stands at. what is put in the air at the start of a frame's
  -- render steps is drawn in that frame, so a host that reads this after
  -- them, keeping an older picture up meanwhile, lets that go once there is
  -- none
  waiting: { [any]: "show" },

  -- fired as it is destroyed, before its steps let go, so what was emitted
  -- under it is cleared rather than left standing
  destroying: GoodSignal.Signal<>,

  frame: (deltaTime: number) -> (),
  setLive: (live: boolean) -> (),

  -- whether all of it is on screen
  shown: () -> boolean,

  -- whether what its effects draw is kept from sight: every piece they make
  -- while it is (hide), and every particle copy it puts in the air, drawn
  -- all at once when it is shown again. a host running it up to a frame
  -- across several real frames shows none of the way
  hidden: boolean,
  hiddenChanged: GoodSignal.Signal<boolean>,
  setHidden: (hidden: boolean) -> (),

  -- whether its particles wait to be put in the air at its time, as they
  -- do while the frames it stands at are not the one its host runs it to
  holding: boolean,
  setHolding: (holding: boolean) -> (),

  -- a piece an effect under it made, with everything in it, kept from sight
  -- while it is hidden, and shown again as it was by `unhide` once the
  -- effect gives it back
  hide: (inst: Instance) -> (),
  unhide: (inst: Instance) -> (),

  destroy: () -> (),
}

-- what a hidden reel hides a piece by: what draws it, never what an effect
-- writes, so an effect posing it meanwhile never shows it
const HIDES = { "BasePart", "Decal", "Beam", "Trail" }

const function hides(inst: Instance): boolean
  for _, class in HIDES do
    if inst:IsA(class) then
      return true
    end
  end

  return false
end

const function treeOf(inst: Instance): { Instance }
  const list = inst:GetDescendants()

  table.insert(list, inst)

  return list
end

local function disconnect(self: Handle)
  self.Connected = false
end

local function insertDepth(depths: { number }, depth: number)
  local at = #depths + 1

  for i, d in depths do
    if d > depth then
      at = i
      break
    end
  end

  table.insert(depths, at, depth)
end

local function slotsOf(): Slots
  local made: Slots = {}

  for _, phases in { COMPUTE, LATE } do
    for _, phase in phases do
      made[phase] = { depths = {}, buckets = {} }
    end
  end

  return made
end

local function insertStep(home: Slots, step: Step)
  local slot = home[step.phase]
  local list = slot.buckets[step.depth]

  if list == nil then
    list = {}
    slot.buckets[step.depth] = list
    insertDepth(slot.depths, step.depth)
  end

  table.insert(list, step)
end

local scheduler = {}

-- told about the owner of a step that threw, set by @mod/lifetime so this
-- module never requires it
scheduler.failed = nil :: ((owner: any) -> ())?

-- run after each depth of a phase and once each half of a frame is done: the
-- mover's batch, so the moves a depth made land in one call before a deeper
-- follower reads them, and before the frame renders
scheduler.after = nil :: (() -> ())?

-- the real seconds every frame so far has stepped, read by an emit's handle to
-- count the time before it first asked for its own
scheduler.now = 0

-- what a spec stands in
scheduler.engine = {
  now = os.clock,
}

local slots = slotsOf()

-- every reel's slots, by reel, until it is destroyed
local reels: { [Reel]: Slots } = {}

-- how many reels there are: while there are none, no step can have moved, and
-- the global passes skip the check of where each step lives
local reelCount = 0

local service: any = RunService
local connection: RBXScriptConnection? = nil
local bound = false
local stopped = false

-- the global frames so far, and the real time the last of them began at
local frames = 0
local began = 0

-- the stamp every step added takes in place of its own, while an emit
-- dispatches: the top of the pins standing, each held by a call of
-- `scheduler.pinning`, NONE for one that pinned nothing
local pinned: Stamp? = nil
local pins: { any } = {}
const NONE = table.freeze({})

-- the pass in progress, kept out here so a throw can re-enter it one step
-- after the thrower. a step must not yield: one that does leaves the pass
-- open, and every frame until it resumes is skipped rather than let run over
-- the pass it left
local bucket: { Step } = {}
local home: Slots = slots
local passer: thread? = nil
local passing = false
local index = 0
local kept = 0
local count = 0
local delta = 0

-- set when a step refreshes a clock off 1 during a pass that began at 1: the
-- rest of that pass is handed scaled deltas
local scaling = false

table.insert(clock.unfolded, function()
  scaling = true
end)

-- the first delta of a step added between global frames is only the time
-- since it was added, so a stall before an emit never reaches what the emit
-- started: none in the frame it was added in, between its halves, the
-- frame's less its lag in the one after, and the whole of any later one
const function firstDelta(step: Step, deltaTime: number)
  const born = step.born :: number

  if born == frames then
    return 0
  end

  step.born = nil

  if born + 1 < frames then
    return deltaTime
  end

  return if step.lag < deltaTime then deltaTime - step.lag else 0
end

-- the real seconds since the global frame began
const function lagNow()
  return math.max(scheduler.engine.now() - began, 0)
end

-- the pass is read into locals, and written back before each step runs so a
-- throw re-enters from where it left off. while every clock runs at 1, as it
-- does unless something set a speed, a pause or a controller, the frame's delta
-- is handed on as it is, at what a frame cost before there were clocks
local function sweep()
  local b, d, c = bucket, delta, count
  local i, k = index, kept

  while i < c do
    i += 1

    local step = b[i]

    if step.Connected then
      index, kept = i, k
      step.run(if step.born == nil then d else firstDelta(step, d))

      -- a refresh took the frame off 1: this step is kept, the rest are scaled
      if scaling then
        if step.Connected then
          k += 1
          b[k] = step
        end

        break
      end
    end

    if step.Connected then
      k += 1
      b[k] = step
    end
  end

  index, kept = i, k
end

-- the same pass with each step's delta scaled by its clock
local function sweepScaled()
  local b, d, c = bucket, delta, count
  local i, k = index, kept
  local frame = clock.frame

  while i < c do
    i += 1

    local step = b[i]

    if step.Connected then
      local timeline = step.clock

      index, kept = i, k
      step.run(
        (if step.born == nil then d else firstDelta(step, d))
          * (if timeline.frame == frame then timeline.factor else clock.factorOf(timeline))
      )
    end

    if step.Connected then
      k += 1
      b[k] = step
    end
  end

  index, kept = i, k
end

-- the scaled pass while a reel exists, which also drops a step moved to
-- another reel's slots. a reel's pass is always this one
local function sweepHomed()
  local b, d, c, h = bucket, delta, count, home
  local i, k = index, kept
  local frame = clock.frame

  while i < c do
    i += 1

    local step = b[i]

    if step.Connected and step.home == h then
      local timeline = step.clock

      index, kept = i, k
      step.run(
        (if step.born == nil then d else firstDelta(step, d))
          * (if timeline.frame == frame then timeline.factor else clock.factorOf(timeline))
      )
    end

    if step.Connected and step.home == h then
      k += 1
      b[k] = step
    end
  end

  index, kept = i, k
end

-- every step still connected runs once, in the order it was added. one added
-- while the pass runs waits for the next pass, and a step that throws is
-- dropped, reported, and its owner told, while the rest of the pass carries on
-- after it. a step added to survive a throw, a service kept for the session,
-- is reported once and kept running
local function runBucket(list: { Step }, deltaTime: number, within: Slots)
  bucket, index, kept, count, delta, home = list, 0, 0, #list, deltaTime, within
  passer = coroutine.running()
  passing = true
  scaling = false

  while true do
    local pass = if reelCount > 0 then sweepHomed elseif clock.uniform then sweep else sweepScaled
    local ok, err = xpcall(pass, debug.traceback)

    if ok then
      if index >= count then
        break
      end

      continue
    end

    local step = bucket[index]

    if not step.warned then
      step.warned = true
      logger.warn(`a step failed with error: {err}`)
    end

    if step.survives then
      if step.Connected then
        kept += 1
        bucket[kept] = step
      end

      continue
    end

    step.Connected = false

    local failed = scheduler.failed

    if failed == nil or step.owner == nil then
      continue
    end

    local told, reason = pcall(failed, step.owner)

    if not told then
      logger.warn(`releasing a failed step's owner failed with error: {reason}`)
    end
  end

  passing = false
  passer = nil

  local total = #list

  for i = count + 1, total do
    kept += 1
    list[kept] = list[i]
  end

  for i = kept + 1, total do
    list[i] = nil
  end
end

local function runAfter()
  local after = scheduler.after

  if after ~= nil then
    after()
  end
end

-- the phase the pass in progress belongs to
local running: string? = nil

local function runPhases(within: Slots, phases: { string }, deltaTime: number)
  if passing then
    logger.warn("a frame of the scheduler started inside a pass, so it was skipped")
    return
  end

  for _, phase in phases do
    local slot = within[phase]
    local depths = slot.depths
    local i = 1

    running = phase

    while i <= #depths do
      local depth = depths[i]

      runBucket(slot.buckets[depth], deltaTime, within)

      -- a deeper follower reads where this depth moved its parts
      runAfter()

      -- a depth added while this one ran may have moved it along
      i = (table.find(depths, depth) :: number) + 1
    end
  end
end

local function bind()
  if bound or stopped then
    return
  end

  bound = true
  began = scheduler.engine.now()

  if service:IsRunning() then
    service:BindToRenderStep(COMPUTE_NAME, Enum.RenderPriority.First.Value, scheduler.compute)
    service:BindToRenderStep(LATE_NAME, Enum.RenderPriority.Last.Value + 1, scheduler.late)
  else
    connection = service.RenderStepped:Connect(scheduler.frame)
  end
end

-- the reel a step belongs to: its clock's, else its owner's, so a step on
-- real time that an effect under a reel owns runs in the reel too
local function reelOf(timeline: clock.Clock?, owner: any?): Reel?
  local reel = if timeline ~= nil then timeline.reel else nil

  if reel == nil and owner ~= nil and owner.clock ~= nil then
    reel = owner.clock.reel
  end

  return reel
end

-- a step advances on the clock it is given, else on its owner's, else on
-- real time. one that belongs to a reel runs only in the reel's frames, and
-- one added to a reel already destroyed never runs
function scheduler.add(
  phase: Phase,
  run: (deltaTime: number) -> (),
  depth: number?,
  owner: any?,
  survives: boolean?,
  timeline: clock.Clock?
): Handle
  local reel = reelOf(timeline, owner)
  local within = if reel ~= nil then reels[reel] else slots

  local step: Step = {
    Connected = within ~= nil,
    Disconnect = disconnect,
    run = run,
    owner = owner,
    clock = timeline or (if owner ~= nil then owner.clock else nil) or clock.REAL,
    survives = survives == true,
    warned = false,
    phase = phase,
    depth = depth or 0,
    home = within or slots,
    born = nil,
    lag = 0,
  }

  if within == nil then
    return step
  end

  insertStep(within, step)

  if reel ~= nil then
    return step
  end

  bind()

  -- one kept for the session is the runtime's own frame work, some of it
  -- timing the engine's frame and none of it started by an emit
  if step.survives then
    return step
  end

  if pinned ~= nil then
    step.born = pinned.born
    step.lag = pinned.lag
  elseif not stopped and not (passing and home == slots) then
    step.born = frames
    step.lag = lagNow()
  end

  return step
end

-- a step added with no owner takes the one that holds it, so a throw ends
-- the holder rather than the step alone, and it advances on the holder's
-- clock from its next frame. one the holder's reel should step moves into it,
-- out of the frame it was added to. a step kept for the session is never
-- adopted
function scheduler.adopt(handle: Handle, owner: any)
  local step = handle :: Step

  if step.Disconnect ~= disconnect or step.owner ~= nil or step.survives then
    return
  end

  step.owner = owner

  if step.clock == clock.REAL and owner.clock ~= nil then
    step.clock = owner.clock
  end

  local reel = reelOf(nil, owner)

  if reel == nil or not step.Connected then
    return
  end

  local within = reels[reel]

  if within == nil then
    step.Connected = false
    return
  end

  if step.home == within then
    return
  end

  step.home = within
  step.born = nil
  insertStep(within, step)
end

-- a reel of its own clock, stepped only by its `frame`. each frame advances
-- every clock factor, so a speed a step changes reaches what hangs below it on
-- the reel's next frame, and runs every phase as the global frame does, always
-- scaled by each step's clock. a frame may not run inside a pass of any frame
function scheduler.reel(): Reel
  local within = slotsOf()
  local reel: Reel

  -- each piece kept from sight, by what its LocalTransparencyModifier was
  const kept: { [Instance]: number } = {}

  const function bring(inst: Instance)
    const was = kept[inst]

    kept[inst] = nil

    pcall(function()
      (inst :: any).LocalTransparencyModifier = was
    end)
  end

  const function bringAll()
    for inst in table.clone(kept) do
      bring(inst)
    end
  end

  reel = {
    clock = nil :: any,
    now = 0,
    live = true,
    liveChanged = GoodSignal.new(),
    waiting = {},
    destroying = GoodSignal.new(),
    hidden = false,
    hiddenChanged = GoodSignal.new(),
    holding = false,

    frame = function(deltaTime: number)
      if passing then
        logger.error("a reel frame cannot run inside a pass of the scheduler")
      end

      if reels[reel] == nil then
        return
      end

      reel.now += deltaTime
      clock.advance()

      local late = clock.late

      clock.late = false
      runPhases(within, COMPUTE, deltaTime)
      runAfter()

      clock.late = true
      runPhases(within, LATE, deltaTime)
      runAfter()

      clock.late = late
    end,

    setLive = function(live: boolean)
      if reel.live == live then
        return
      end

      reel.live = live
      reel.liveChanged:Fire(live)
    end,

    shown = function()
      return next(reel.waiting) == nil
    end,

    setHidden = function(hidden: boolean)
      if reel.hidden == hidden then
        return
      end

      reel.hidden = hidden

      if not hidden then
        bringAll()
      end

      reel.hiddenChanged:Fire(hidden)
    end,

    setHolding = function(holding: boolean)
      reel.holding = holding
    end,

    hide = function(inst: Instance)
      if not reel.hidden then
        return
      end

      for _, each in treeOf(inst) do
        if kept[each] ~= nil or not hides(each) then
          continue
        end

        const piece: any = each

        pcall(function()
          const was = piece.LocalTransparencyModifier

          piece.LocalTransparencyModifier = 1
          kept[each] = was
        end)
      end
    end,

    unhide = function(inst: Instance)
      if next(kept) == nil then
        return
      end

      for _, each in treeOf(inst) do
        if kept[each] ~= nil then
          bring(each)
        end
      end
    end,

    destroy = function()
      if reels[reel] == nil then
        return
      end

      reel.destroying:Fire()
      reels[reel] = nil
      reelCount -= 1

      for _, slot in within do
        for _, list in slot.buckets do
          for _, step in list do
            step.Connected = false
          end
        end
      end

      bringAll()
      table.clear(reel.waiting)
      reel.liveChanged:DisconnectAll()
      reel.hiddenChanged:DisconnectAll()
      reel.destroying:DisconnectAll()
    end,
  }

  reel.clock = clock.rooted(reel)
  reels[reel] = within
  reelCount += 1

  return reel
end

-- the first half of a frame: every clock's factor for the frame, undoing
-- what the last one left on shared targets, the waits that are due, then
-- every step that computes a value
function scheduler.compute(deltaTime: number)
  clock.late = false

  if not passing then
    scheduler.now += deltaTime
    frames += 1
    began = scheduler.engine.now()

    -- only a call that yielded can leave a pin standing between frames
    if #pins > 0 then
      table.clear(pins)
      pinned = nil
    end

    clock.tick()
  end

  runPhases(slots, COMPUTE, deltaTime)

  runAfter()
end

-- the second half: the camera shake, then the screens, then whatever follows
-- a parent, shallowest first, and last the ticks of the constant loops, so
-- what a tick spawns is drawn as it starts and steps from the next frame on,
-- as every piece before it did
function scheduler.late(deltaTime: number)
  clock.late = true
  runPhases(slots, LATE, deltaTime)

  runAfter()
end

-- whether the caller is a step, or a callback a step made, on the pass's own
-- thread, where a yield would leave the pass open. a thread a step resumed is
-- not the pass, and may yield
function scheduler.inPass()
  return passing and coroutine.running() == passer
end

-- whether the caller runs in a frame's last phase, so that what it makes is
-- drawn where it spawns before its first step
function scheduler.ticking()
  return passing and running == "emit"
end

-- what a step added now, or an emit started now, leaves out of its first
-- frame: the real seconds since the global frame began, or the stamp pinned.
-- none in a pass of that frame, which keeps the frame's timing, or while the
-- scheduler is stopped, whose frames, if any, are stepped by hand
function scheduler.stamp(): Stamp?
  if pinned ~= nil then
    return pinned
  end

  if stopped or (passing and home == slots) then
    return nil
  end

  const lag = lagNow()

  return { born = frames, lag = lag, at = scheduler.now + lag }
end

-- a stamp that hands a step its first frame whole, as one added in a pass
-- takes it
scheduler.WHOLE = table.freeze({ born = -math.huge, lag = 0, at = 0 }) :: Stamp

-- a call of `scheduler.pinning` ended: its own pin taken off, wherever it
-- stands, and the pin below the top made current, whether or not fn threw
local function unpin(entry: any, ok: boolean, ...: any)
  for i = #pins, 1, -1 do
    if pins[i] == entry then
      table.remove(pins, i)
      break
    end
  end

  const top = pins[#pins]

  pinned = if top == nil or top == NONE then nil else top

  if not ok then
    error((...), 0)
  end

  return ...
end

-- fn called with `stamp` pinned, answering what fn answers: every step added
-- meanwhile, in a pass or out of one, takes it as its own, and so does a
-- thread fn wakes at once. the pin holds until fn returns or throws, across
-- any yield of fn itself, so a call that yielded leaves it on whatever runs
-- meanwhile; none of the runtime's do, since a layer's body runs on a thread
-- `lifetime.run` spawns and its first yield hands back to the dispatch, and a
-- step a layer adds after that takes its own stamp, or the pin of a call
-- running when it resumes. pins stack, each call taking only its own off, so
-- calls that end out of order leave none behind, and any still standing as a
-- global frame begins are dropped
function scheduler.pinning<A..., R...>(stamp: Stamp?, fn: (A...) -> R..., ...: A...): R...
  const entry = stamp or NONE

  table.insert(pins, entry)
  pinned = stamp

  return unpin(entry, pcall(fn, ...))
end

function scheduler.frame(deltaTime: number)
  scheduler.compute(deltaTime)
  scheduler.late(deltaTime)
end

-- a running game gets a binding for each half, around the camera scripts; the
-- editor drives its camera with no binding, so one connection runs both
function scheduler.start(runService: any?)
  stopped = false

  -- a bound scheduler is unbound from the service it bound to
  if not bound then
    service = runService or RunService
  end

  bind()
end

-- nothing steps until the scheduler is started again, and no step added in
-- the meantime binds it
function scheduler.stop()
  stopped = true

  if not bound then
    return
  end

  bound = false

  local current = connection

  if current ~= nil then
    connection = nil
    current:Disconnect()
    return
  end

  service:UnbindFromRenderStep(COMPUTE_NAME)
  service:UnbindFromRenderStep(LATE_NAME)
end

return scheduler
