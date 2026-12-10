const clock = require("@mod/clock")
const logger = require("@mod/logger")
const utility = require("@mod/utility")
const scheduler = require("@mod/scheduler")

const keys = require("@mod/sequence/keys")
const tags = require("@mod/sequence/tags")
const place = require("@mod/sequence/place")
const format = require("@mod/sequence/format")
const options = require("@mod/sequence/options")
const animate = require("@mod/sequence/animate")
const movement = require("@mod/sequence/movement")
const timeline = require("@mod/sequence/timeline")
const event_code = require("@mod/sequence/event_code")
const camera_drive = require("@mod/sequence/camera_drive")
const camera_track = require("@mod/sequence/camera_track")

const GoodSignal = require("@pkg/GoodSignal")

const Players = game:GetService("Players")

-- what the runtime hands the player, which never requires a service itself
export type Host = {
  setup: boolean,
  emit: (...any) -> any,
  prepare: ((...any) -> any)?,
  enable: (obj: Instance, options: any?) -> (),
  disable: (obj: Instance) -> (),
  load: ((model: Model, id: number) -> AnimationTrack?)?,
  find: ((model: Model, id: number) -> AnimationTrack?)?,
  ownerOf: ((model: Model) -> animate.Owner?)?,
}

export type Handle = {
  Stop: (self: Handle) -> (),
  Clear: (self: Handle) -> (),
  IsPlaying: (self: Handle) -> boolean,
  Ended: GoodSignal.Signal<>,
  GetEventSignal: (self: Handle, name: string) -> GoodSignal.Signal<>,
  SetMovement: (self: Handle, rig: string | Model, given: movement.Movement) -> (),
  SetPartMovement: (self: Handle, part: string, given: movement.Movement) -> (),
}

export type MovementKey = { time: number, offset: CFrame, style: string, direction: string }

export type Sequence = {
  Play: (self: Sequence, given: unknown?) -> Handle,
  MovementKeys: (self: Sequence, rig: string) -> { MovementKey },
}

type Lend = (step: Instance, parent: Instance, found: Instance?) -> Instance?

-- a loaded track that does not drive, played from its rig's start frame
type Follower = { track: AnimationTrack, start: number, playing: boolean, speed: number }

type Read = {
  data: format.Data,
  plan: timeline.Plan,
  found: { [format.Item]: Instance },
  groupOf: { [format.Item]: format.Group },
  rigCopies: { [Instance]: format.Group },
  events: event_code.Entries,
  camera: camera_track.Track?,
}

const player = {}

-- every attachment a play added to a mapped model, to the plays still using
-- it: overlapping plays on one character share one and the last takes it out
const Lent: { [Instance]: number } = {}

-- between the last lap's marks and the next's in one frame
const LAP = {} :: timeline.Mark

-- seconds of real time a loaded track has to load before the play gives up
-- on it: an animation the game may not use is refused after LoadAnimation
-- answers, and never gets a Length
const LOAD_GRACE = 3

-- how far ahead of its frame a world clip's effect is prepared, in seconds:
-- time for a few of the engine's cuts, and near enough that what an effect
-- keeps for a clip is still kept when it fires
const PREPARE_AHEAD = 2

-- the properties that point at another instance, as the export points them
-- at its own copies; a joint binds the parts it names, and only a Beam or a
-- Trail may have an attachment the model lacks added for it
const REFERENCES = {
  { class = "Beam", properties = { "Attachment0", "Attachment1" }, joint = false, lends = true },
  { class = "Trail", properties = { "Attachment0", "Attachment1" }, joint = false, lends = true },
  { class = "Constraint", properties = { "Attachment0", "Attachment1" }, joint = true, lends = false },
  { class = "JointInstance", properties = { "Part0", "Part1" }, joint = true, lends = false },
  { class = "WeldConstraint", properties = { "Part0", "Part1" }, joint = true, lends = false },
  { class = "NoCollisionConstraint", properties = { "Part0", "Part1" }, joint = false, lends = false },
  { class = "ObjectValue", properties = { "Value" }, joint = false, lends = false },
  { class = "Highlight", properties = { "Adornee" }, joint = false, lends = false },
  { class = "BillboardGui", properties = { "Adornee" }, joint = false, lends = false },
  { class = "SurfaceGui", properties = { "Adornee" }, joint = false, lends = false },
}

const function sequenceIn(folder: Instance): Instance
  if typeof(folder) ~= "Instance" then
    logger.error(`sequence takes the folder the sequencer exported, not a {typeof(folder)}`)
  end

  if folder:GetAttribute("version") ~= nil then
    return folder
  end

  local found: Instance? = nil

  for _, child in folder:GetChildren() do
    if child:GetAttribute("version") == nil then
      continue
    end

    if found then
      logger.error(`{folder:GetFullName()} holds more than one sequence: pass the one to play`)
    end

    found = child
  end

  if found == nil then
    logger.error(`{folder:GetFullName()} holds no sequence: pass the folder the sequencer exported`)
  end

  return found :: Instance
end

const function refuse(sequence: Instance, refusal: format.Refusal)
  const name = sequence:GetFullName()

  if refusal.why == "unversioned" then
    logger.error(`{name} has no format version the sequencer writes, so it is not a sequence the sequencer made`)
  end

  if refusal.need == format.MALFORMED then
    logger.error(`{name}'s needs attribute is not text, so what it needs cannot be read: export it again`)
  end

  const runtime = if refusal.runtime then `forge-vfx {refusal.runtime} or later` else "a newer forge-vfx"

  if refusal.why == "newer" then
    logger.error(
      `this sequence needs {runtime}: {name} is format {refusal.version}, and this forge-vfx reads formats up to {format.VERSION}`
    )
  end

  logger.error(`this sequence needs {runtime}: {name} uses {refusal.need}, which this forge-vfx does not play`)
end

const function rowName(group: format.Group, item: format.Item?): string
  return if item then `{group.name}.{item.name}` else group.name
end

-- false when `target` is not a class `property` takes
const function pointAt(inst: Instance, property: string, target: Instance): boolean
  return (pcall(function()
    (inst :: any)[property] = target
  end))
end

-- `target`'s path down from `root`, and its twin at that path in `model`:
-- each step by name, a child of the same class first, through `lend` if given
const function twinOf(root: Instance, target: Instance, model: Instance?, lend: Lend?): (Instance?, string)
  const chain = {}
  local at = target

  while at ~= root do
    table.insert(chain, 1, at)
    at = at.Parent :: Instance
  end

  const names = {}
  local found = model

  for _, step in chain do
    table.insert(names, step.Name)

    if found == nil then
      continue
    end

    local match: Instance? = nil

    for _, child in found:GetChildren() do
      if child.Name ~= step.Name then
        continue
      end

      if child.ClassName == step.ClassName then
        match = child

        break
      end

      match = match or child
    end

    found = if lend then lend(step, found, match) else match
  end

  return found, if #names > 0 then table.concat(names, ".") else root.Name
end

-- every tag found in one walk of the export; a row in a rig group looks in
-- that group's rig copy first, as Studio does
const function resolve(
  sequence: Instance,
  data: format.Data
): ({ [format.Item]: Instance }, { [format.Item]: format.Group }, { [Instance]: format.Group })
  const wanted = {}

  for _, group in data.groups do
    if group.tag then
      wanted[group.tag] = true
    end

    for _, item in group.items do
      if type(item.tag) == "string" and item.tag ~= "" then
        wanted[item.tag] = true
      end
    end
  end

  const index: { [string]: { Instance } } = {}
  const scope = sequence.Parent or sequence

  for _, inst in scope:GetDescendants() do
    for _, tag in inst:GetTags() do
      if not wanted[tag] then
        continue
      end

      const list = index[tag] or {}

      index[tag] = list
      table.insert(list, inst)
    end
  end

  const function tagged(tag: string): { Instance }
    return index[tag] or {}
  end

  const function find(tag: string?, scopes: { Instance }, what: string): Instance?
    if type(tag) ~= "string" or tag == "" then
      logger.warn(`{what} names nothing to play, so it is skipped`)

      return nil
    end

    const found, count = tags.resolve(tag, scopes, tagged)

    if found == nil and count == 0 then
      logger.warn(`{what} is not in the export, so it is skipped`)
    elseif found == nil then
      logger.warn(`{count} instances in the export wear {what}'s tag, so it is skipped`)
    end

    return found
  end

  const found = {}
  const groupOf = {}
  const rigCopies = {}
  const rigNamed = {}

  -- a rig group with no copy in the export, to whether a row of it is missing
  const uncopied: { [format.Group]: boolean } = {}

  for _, group in data.groups do
    local copy: Instance? = nil

    if group.kind == format.RIG then
      rigNamed[group.name] = group
    end

    -- a rig's copy may be left out of the export: what it held is warned
    -- below, once it is known whether it stands in Effects
    if group.kind == format.RIG and group.tag then
      const resolved, count = tags.resolve(group.tag, {}, tagged)

      copy = resolved

      if copy == nil and count > 0 then
        logger.warn(`{count} instances in the export wear rig {group.name}'s tag, so its copy is not used`)
      elseif copy == nil then
        uncopied[group] = false
      end
    end

    if copy then
      rigCopies[copy] = group
    end

    const scopes = if copy and copy:IsA("Model") then { copy } else {}

    for _, item in group.items do
      groupOf[item] = group

      if item.kind ~= format.CLIP and item.kind ~= format.PART then
        continue
      end

      const what = rowName(group, item)
      const inst = find(item.tag, scopes, what)

      if inst == nil then
        if uncopied[group] ~= nil then
          uncopied[group] = true
        end

        continue
      end

      if not inst.Archivable then
        logger.warn(`{what} is not Archivable, so it cannot be copied and is skipped`)
      elseif item.kind == format.PART and not inst:IsA("PVInstance") then
        logger.warn(`{what} is a {inst.ClassName}, not a part or model, so it is skipped`)
      else
        found[item] = inst
      end
    end
  end

  -- the Model under Effects marked and named for a rig stands in for it: the
  -- followed effects and the references into the rig sit along its paths there
  const effects = scope:FindFirstChild(format.EFFECTS)

  if effects then
    for _, holder in effects:GetChildren() do
      const group = rigNamed[holder.Name]

      if group and holder:IsA("Model") and holder:GetAttribute(format.RIG_HOLDER) == true then
        rigCopies[holder] = group
        uncopied[group] = nil
      end
    end
  end

  -- an export made before effects left the rigs kept the followed ones in
  -- the rig's copy, so with Rigs deleted they are the rows not found
  for group, missing in uncopied do
    if missing then
      logger.warn(
        `rig {group.name} has no copy in Rigs and no stand-in under Effects, so its rows not found in the export are skipped`
      )
    end
  end

  return found, groupOf, rigCopies
end

-- the events module's tabs by event key; one that fails to load warns once
-- and plays no code
const function eventsOf(sequence: Instance): event_code.Entries
  local module: ModuleScript? = nil

  -- by name and class: a rig group's folder may be named Events too
  for _, child in sequence:GetChildren() do
    if child.Name == format.EVENTS and child:IsA("ModuleScript") then
      module = child

      break
    end
  end

  if module == nil then
    return {}
  end

  const entries, err = event_code.load(module)

  if entries == nil then
    logger.warn(`{module:GetFullName()} failed to load, so no event code runs: {err}`)

    return {}
  end

  return entries
end

-- the export's baked camera path; a sequence with none never moves the camera
const function cameraOf(sequence: Instance, fps: number): camera_track.Track?
  const stored = sequence:GetAttribute(format.CAMERA_TRACK)

  if stored == nil then
    return nil
  end

  const name = sequence:GetFullName()

  if type(stored) ~= "string" then
    logger.error(
      `{name}'s {format.CAMERA_TRACK} attribute is not text, so its camera path cannot be read: export it again`
    )
  end

  const track, why = camera_track.decode(stored)

  if track == nil then
    logger.error(`{name}'s camera path cannot be played: {why}`)
  end

  const baked = (track :: camera_track.Track).fps

  -- f32 in the track, so an fps like 59.94 never reads back exactly
  if math.abs(baked - fps) > 1e-3 then
    logger.error(`{name}'s camera path is baked at {baked} fps but the sequence runs at {fps}: export it again`)
  end

  return track
end

const function readOf(folder: Instance): Read
  const sequence = sequenceIn(folder)
  const data, refusal = format.read(sequence :: Folder)

  if data == nil then
    refuse(sequence, refusal :: format.Refusal)
  end

  const read = data :: format.Data
  const names = {}

  for _, group in read.groups do
    if group.kind ~= format.RIG then
      continue
    end

    if names[group.name] then
      logger.error(`two rig groups are named {group.name}: rename one in the sequencer`)
    end

    names[group.name] = true
  end

  const found, groupOf, rigCopies = resolve(sequence, read)

  return {
    data = read,
    plan = timeline.plan(read),
    found = found,
    groupOf = groupOf,
    rigCopies = rigCopies,
    events = eventsOf(sequence),
    camera = cameraOf(sequence, read.fps),
  }
end

const function toRootOf(model: Model?): CFrame?
  const root = place.rootOf(model)

  if model == nil or root == nil then
    return nil
  end

  return model:GetPivot():ToObjectSpace(root.CFrame)
end

const function localCharacter(): Model?
  const localPlayer = Players.LocalPlayer

  return if localPlayer then localPlayer.Character else nil
end

-- a clone wearing none of its item's tags, so the export's row still finds
-- only the original; a loop tag stays, so what loops in the part loops on
const function untagItems(inst: Instance)
  const list = inst:GetDescendants()

  table.insert(list, inst)

  for _, each in list do
    for _, tag in each:GetTags() do
      if string.sub(tag, 1, #format.ITEM_PREFIX) == format.ITEM_PREFIX then
        each:RemoveTag(tag)
      end
    end
  end
end

const function anchor(inst: Instance)
  const list = inst:GetDescendants()

  table.insert(list, inst)

  for _, each in list do
    if each:IsA("BasePart") then
      each.Anchored = true
    end
  end
end

-- the rig's uploaded animation, and whether the play loaded it. another
-- player's client plays that player's character, and a track it loads there
-- replicates here: the play follows one that is playing and loads none, as
-- a load here would play the animation twice
const function animationOf(host: Host, group: format.Group, model: Model): (AnimationTrack?, boolean)
  const id = group.animationId :: number
  const ownerOf: (Model) -> animate.Owner? = host.ownerOf or animate.ownerOf
  const find: (Model, number) -> AnimationTrack? = host.find or animate.find
  const load: (Model, number) -> AnimationTrack? = host.load or animate.load

  if ownerOf(model) == "other" then
    return find(model, id), false
  end

  const ok, result = pcall(load, model, id)

  if not ok then
    logger.warn(`rigs.{group.name}'s animation failed to load, so it does not play: {result}`)

    return nil, false
  end

  if result == nil then
    logger.warn(`rigs.{group.name}.model has no Animator yet, so its animation does not play`)

    return nil, false
  end

  -- one press plays once, as the sequencer previews it, whatever the
  -- KeyframeSequence's Loop said; set again once the asset lands
  result.Looped = false

  return result, true
end

-- a loaded track and its Animation go once its fade is over, so plays never
-- pile tracks up on one Animator
const function release(track: AnimationTrack)
  const fading = track.IsPlaying and track.Length > 0
  const animation = track.Animation

  const function drop()
    track:Destroy()

    if animation then
      animation:Destroy()
    end
  end

  track:Stop()

  if fading then
    track.Ended:Once(drop)
  else
    drop()
  end
end

const function play(read: Read, host: Host, given: unknown?): Handle
  if not host.setup then
    logger.error("not initialized")
  end

  if utility.SERVER_CONTEXT then
    logger.error("a sequence plays on clients only: tell every client to play it")
  end

  const data, plan = read.data, read.plan
  const checked = options.check(data, given)

  -- the main rig is the first rig group in the order the cards show
  local main: format.Group? = nil

  for _, group in data.groups do
    if group.kind == format.RIG then
      main = group

      break
    end
  end

  const mainModel = if main then checked.rigs[main.name].model else nil
  const origin = place.originOf(checked.origin, mainModel)

  if origin == nil then
    if main then
      logger.error(`map rigs.{main.name}.model or pass origin: the sequence is laid out from its first rig's root`)
    end

    logger.error("pass origin: the sequence has no rig group to lay it out from")
  end

  const at = origin :: CFrame
  const character = localCharacter()
  const mainToRoot = toRootOf(mainModel) or CFrame.identity
  const rigs: { [format.Group]: movement.Rig } = {}
  const byName: { [string]: movement.Rig } = {}

  -- the World group's stand-in rig sits on the origin and moves nothing
  const world: movement.Rig = {
    kind = "rig",
    model = nil,
    spot = at,
    toRoot = CFrame.identity,
    keys = {},
    movement = movement.AUTO,
    write = nil,
    done = true,
  }

  local track: AnimationTrack? = nil
  local offset = 0

  -- every track the play loaded, which it stops at its end; a given track
  -- is the game's
  const loaded: { AnimationTrack } = {}
  const followers: { Follower } = {}

  -- each loaded track with no Length yet, to its rig group
  const loading: { [AnimationTrack]: format.Group } = {}

  for _, group in data.groups do
    if group.kind ~= format.RIG then
      rigs[group] = world

      continue
    end

    const entry = checked.rigs[group.name]
    const model = entry.model
    const rig: movement.Rig = {
      kind = "rig",
      model = model,
      spot = place.spotOf(at, group.rest, model),
      toRoot = toRootOf(model) or mainToRoot,
      keys = group.keys,
      movement = entry.movement,
      write = nil,
      done = false,
    }

    movement.set(rig, entry.movement, character)
    rigs[group] = rig
    byName[group.name] = rig

    local rigTrack = entry.track
    local made = false

    if rigTrack == nil and model and entry.animate and group.animationId then
      rigTrack, made = animationOf(host, group, model)
    end

    if made then
      table.insert(loaded, rigTrack :: AnimationTrack)
      loading[rigTrack :: AnimationTrack] = group
    end

    if track == nil and rigTrack then
      track = rigTrack
      offset = group.start
    elseif made then
      table.insert(followers, { track = rigTrack :: AnimationTrack, start = group.start, playing = false, speed = 1 })
    end
  end

  -- the camera is placed from the main rig's root where the bake measured
  -- it, at the path's first frame: where its keys have it then, or where it
  -- stands on "none"
  const path = if checked.camera then read.camera else nil
  const mainRig = if main then rigs[main] else world
  const drive = if path
    then camera_drive.new(path, function()
      return workspace.CurrentCamera
    end, function()
      return movement.rootAt(mainRig, path.first)
    end)
    else nil

  const playClock = clock.new(clock.global)
  const state = timeline.start(plan, offset, track ~= nil)

  if track and table.find(loaded, track) then
    track:Play()
  end

  const reading: timeline.Reading = { time = 0, playing = false, speed = 1, length = 0, looped = false }
  const ended = GoodSignal.new()

  -- the marks the compute step crossed, fired by the emit step
  const pending: { timeline.Mark } = {}

  -- every copy out, to what is destroyed with it: the copy, or the stand-in
  -- part holding it
  const live: { [Instance]: Instance } = {}

  const emits: { [any]: true } = {}

  -- each effect being prepared ahead of its clip, to the copy it is prepared on
  const readying: { [any]: Instance } = {}

  -- the clip marks in frame order, and the first not yet looked at this lap
  const coming: { timeline.Mark } = {}
  local upcoming = 1

  for _, mark in plan.marks do
    if mark.kind == "clip" then
      table.insert(coming, mark)
    end
  end

  const holds: { [number]: Instance } = {}
  const parts: { movement.Part } = {}
  const signals: { [string]: GoodSignal.Signal<> } = {}
  const warned: { [any]: true } = {}

  -- the event code threads still running
  const running: { [thread]: true } = {}

  -- the attachments this play added to a mapped model, or uses where another
  -- play added them
  const borrowed: { [Instance]: true } = {}

  local speed = 1
  local waited = 0
  local lap = 0
  local done = false
  local ending = false
  local holder: Folder? = nil
  local compute: scheduler.Handle
  local emitting: scheduler.Handle
  local framing: scheduler.Handle? = nil

  -- one entry per keyed part row, so its movement can be set before it is out
  for _, item in plan.parts do
    table.insert(parts, {
      kind = "part",
      name = item.name,
      clone = nil,
      first = nil,
      keys = item.keys,
      movement = checked.parts[item.name],
      write = nil,
      done = false,
    })
  end

  const function anyOut(): boolean
    for _, entry in parts do
      if entry.clone then
        return true
      end
    end

    return false
  end

  const function warnOnce(key: any, message: string)
    if warned[key] then
      return
    end

    warned[key] = true
    logger.warn(message)
  end

  const function borrow(point: Instance)
    if borrowed[point] then
      return
    end

    borrowed[point] = true
    Lent[point] = (Lent[point] or 0) + 1
  end

  -- an attachment the artist added to the rig in Studio, which the game's
  -- model lacks, added under its part for the play at the same place on it
  const function lend(step: Instance, parent: Instance, found: Instance?): Instance?
    if found then
      if Lent[found] then
        borrow(found)
      end

      return found
    end

    if step.ClassName ~= "Attachment" or not parent:IsA("BasePart") then
      return nil
    end

    const point = Instance.new("Attachment")

    point.Name = step.Name
    point.CFrame = (step :: Attachment).CFrame
    point.Archivable = false
    point.Parent = parent
    borrow(point)

    return point
  end

  -- a clone's references into a rig's copy in the export pointed at the same
  -- path in the model the game mapped to it; one the model lacks stays and
  -- warns, save a Beam's or Trail's attachment, which is added. only a followed clip's joints move: any other copy is placed on
  -- its own, and a joint would bind the game's model to it
  const function relink(copy: Instance, what: string, joints: boolean)
    if next(read.rigCopies) == nil then
      return
    end

    const list = copy:GetDescendants()

    table.insert(list, copy)

    for _, inst in list do
      for _, entry in REFERENCES do
        if (entry.joint and not joints) or not inst:IsA(entry.class) then
          continue
        end

        for _, property in entry.properties do
          const target = (inst :: any)[property]

          if target == nil or target == copy or target:IsDescendantOf(copy) then
            continue
          end

          local root = target

          while root and read.rigCopies[root] == nil do
            root = root.Parent
          end

          if root == nil then
            continue
          end

          const group = read.rigCopies[root]
          const model = rigs[group].model
          const twin, path = twinOf(root, target, model, if entry.lends then lend else nil)

          if twin and pointAt(inst, property, twin) then
            continue
          end

          const lacks = if model
            then `{model.Name} has no {target.ClassName} there`
            else `rig {group.name} has no model mapped`

          warnOnce(
            `{what}:{inst.Name}:{property}:{path}`,
            `{what}: {inst.Name}'s {property} points at {path} in rig {group.name}, and {lacks}, so it still points into the export`
          )
        end
      end
    end
  end

  const function holderOf(): Folder
    if holder then
      return holder
    end

    const made = Instance.new("Folder")

    made.Name = data.name
    made.Archivable = false
    made:AddTag(utility.CLEANUP_TAG)
    made.Parent = workspace
    holder = made

    return made
  end

  -- the holder and the attachments added for the play go once it is over
  -- and nothing it put out is left
  const function settle()
    if not done or next(live) ~= nil or anyOut() then
      return
    end

    if holder then
      holder:Destroy()
      holder = nil
    end

    for point in borrowed do
      const count = (Lent[point] or 1) - 1

      Lent[point] = if count > 0 then count else nil

      if count <= 0 then
        point:Destroy()
      end
    end

    table.clear(borrowed)
  end

  const function remove(copy: Instance)
    const out = live[copy]

    if out == nil then
      return
    end

    live[copy] = nil
    out:Destroy()
    settle()
  end

  const function dropParts()
    for _, entry in parts do
      if entry.clone then
        entry.clone:Destroy()
      end

      entry.clone = nil
      entry.first = nil
      entry.write = nil
    end
  end

  -- the play's end: each keyed part's clone switched off where it stands
  -- and taken away once its particles have faded, as a hold is at its off,
  -- rather than cut with them still in the air
  const function fadeParts()
    for _, entry in parts do
      const clone = entry.clone

      if clone then
        entry.clone = nil
        live[clone] = clone
        host.disable(clone)
        task.delay(place.fadeOf(clone), remove, clone)
      end
    end

    dropParts()
  end

  const function off(index: number)
    const copy = holds[index]

    if copy == nil then
      return
    end

    holds[index] = nil

    const fade = place.fadeOf(copy)

    host.disable(copy)
    task.delay(fade, remove, copy)
  end

  const function clip(index: number, frame: number)
    const item = plan.clips[index]
    const effect = read.found[item]

    if effect == nil then
      return
    end

    const group = read.groupOf[item]
    const rig = rigs[group]
    const follows = item.attach ~= format.ATTACH_WORLD and item.attach ~= format.CAMERA
    local parent: Instance? = nil

    if follows then
      if rig.model == nil then
        warnOnce(
          group,
          if group.kind == format.RIG
            then `rig {group.name} has no model mapped, so its followed clips are skipped`
            else `{group.name} has no rig to follow, so its followed clips are skipped`
        )

        return
      end

      parent = place.followParent(effect, rig.model, lend)

      if parent == nil then
        warnOnce(item, `{rowName(group, item)}'s place in {rig.model.Name} is missing, so it is skipped`)

        return
      end
    end

    const copy = effect:Clone()

    place.quiet(copy)
    relink(copy, rowName(group, item), follows)

    if item.attach == format.ATTACH_WORLD then
      const offsetBy = if typeof(item.offset) == "CFrame" then item.offset else CFrame.identity
      const out = place.world(effect, copy, keys.world(movement.rootAt(rig, frame), offsetBy))

      out.Parent = holderOf()
      live[copy] = out
    elseif follows then
      copy.Parent = parent
      live[copy] = copy
    else
      -- what held a camera clip's effect under Studio's camera is not exported
      if copy:IsA("ParticleEmitter") then
        warnOnce(
          item,
          `{rowName(group, item)} is an emitter played straight under the camera, where it draws nothing: make the part holding it the clip's effect`
        )
      end

      copy.Parent = workspace.CurrentCamera
      live[copy] = copy
    end

    if item.mode == format.HOLD then
      off(index)

      const enabled, err = pcall(host.enable, copy, { clock = playClock })

      if not enabled then
        remove(copy)
        logger.warn(`{rowName(group, item)} failed to play: {err}`)

        return
      end

      holds[index] = copy

      return
    end

    const ok, env = pcall(host.emit, copy, { clock = playClock })

    if not ok then
      remove(copy)
      logger.warn(`{rowName(group, item)} failed to play: {env}`)

      return
    end

    emits[env] = true
    env.Finished:finally(function()
      emits[env] = nil
      remove(copy)
    end)
  end

  -- a world clip's effect prepared where the clip will put it: a copy placed
  -- as the clip's own is, cut down to what prepares and unseen, gone once it
  -- is ready. a followed clip is placed where its rig's part is as it fires
  -- and a camera clip where the camera is, which nothing knows ahead
  const function ready(index: number, frame: number)
    const item = plan.clips[index]
    const effect = read.found[item]
    const prepare = host.prepare

    if prepare == nil or effect == nil or item.attach ~= format.ATTACH_WORLD or not place.prepares(effect) then
      return
    end

    const rig = rigs[read.groupOf[item]]

    -- a rig the game moves is read where it stands as the clip fires
    if rig.movement == movement.NONE and place.rootOf(rig.model) ~= nil then
      return
    end

    const copy = effect:Clone()

    place.quiet(copy)

    const offsetBy = if typeof(item.offset) == "CFrame" then item.offset else CFrame.identity
    const out = place.world(effect, copy, keys.world(movement.rootAt(rig, frame), offsetBy))

    place.bare(copy)
    out.Parent = holderOf()

    const ok, env = pcall(prepare, copy)

    if not ok then
      out:Destroy()
      logger.warn(`{rowName(read.groupOf[item], item)} failed to prepare: {env}`)

      return
    end

    readying[env] = out
    env.Finished:finally(function()
      if readying[env] then
        readying[env] = nil
        out:Destroy()
        settle()
      end
    end)
  end

  -- every clip within PREPARE_AHEAD of the frame the clock stands at, once a
  -- lap. one due on this very frame gains nothing from it
  const function readyAhead()
    const horizon = state.frame + PREPARE_AHEAD * plan.fps

    while upcoming <= #coming and coming[upcoming].frame <= horizon do
      const mark = coming[upcoming]

      upcoming += 1

      if mark.frame > state.frame then
        const ok, err = pcall(ready, mark.index, mark.frame)

        if not ok then
          logger.warn(`a clip at frame {mark.frame} of {data.name} failed to prepare: {err}`)
        end
      end
    end
  end

  const function part(index: number, frame: number)
    const item = plan.parts[index]
    const source = read.found[item]

    if source == nil then
      return
    end

    const entry = parts[index]
    const clone = source:Clone()

    if entry.clone then
      entry.clone:Destroy()
    end

    untagItems(clone)
    relink(clone, rowName(read.groupOf[item], item), false)
    anchor(clone)
    movement.out(entry, clone, movement.rootAt(rigs[read.groupOf[item]], frame), state.frame)
    clone.Parent = holderOf()
  end

  -- the signal first, then each tab of the event's code on a thread of its own
  const function event(index: number)
    const item = plan.events[index]
    const signal = signals[item.name]

    if signal then
      signal:Fire()
    end

    const tabs = if type(item.key) == "string" then read.events[item.key] else nil

    -- a handler or a tab may have stopped or cleared the play: what is left
    -- of the event's code no longer runs
    if done or type(tabs) ~= "table" then
      return
    end

    for thread in running do
      if coroutine.status(thread) == "dead" then
        running[thread] = nil
      end
    end

    for _, tab in tabs do
      if done then
        break
      end

      const thread = event_code.run(tab, item.name)

      if coroutine.status(thread) ~= "dead" then
        running[thread] = true
      end
    end
  end

  const function fire(mark: timeline.Mark)
    if mark == LAP then
      dropParts()
    elseif mark.kind == "clip" then
      clip(mark.index, mark.frame)
    elseif mark.kind == "off" then
      off(mark.index)
    elseif mark.kind == "part" then
      part(mark.index, mark.frame)
    else
      event(mark.index)
    end
  end

  const function finish()
    if done then
      return
    end

    done = true
    ending = false
    compute:Disconnect()
    emitting:Disconnect()

    if framing then
      framing:Disconnect()
    end

    if drive then
      drive.stop()
    end

    for index in holds do
      off(index)
    end

    -- nothing more of the play will fire
    for env, out in readying do
      readying[env] = nil
      env.Clear()
      out:Destroy()
    end

    clock.drop(playClock)
    fadeParts()

    for _, each in loaded do
      release(each)
    end

    table.clear(loaded)
    settle()
    ended:Fire()
  end

  -- a loaded track that does not drive plays from the frame its rig starts
  -- on, once the driver is seen playing, at the clock's speed, and from that
  -- frame again each lap
  const function follow(wrapped: boolean)
    for _, follower in followers do
      if wrapped and follower.playing then
        follower.playing = false
        follower.track:Stop()
      end

      if not follower.playing and state.seen and state.frame >= follower.start then
        follower.playing = true
        follower.speed = 1
        follower.track:Play()
        follower.track.TimePosition = (state.frame - follower.start) / plan.fps
      end

      if follower.playing and follower.speed ~= speed then
        follower.speed = speed
        follower.track:AdjustSpeed(speed)
      end
    end
  end

  -- a loaded track that has not loaded within the grace warns, goes, and
  -- leaves its rig on the sequence's clock, a driver handing over to the
  -- own clock from the frame it held
  const function awaitLoads(deltaTime: number)
    if next(loading) == nil then
      return
    end

    waited += deltaTime

    for each, group in loading do
      if each.Length > 0 then
        loading[each] = nil
        each.Looped = false

        continue
      end

      if waited < LOAD_GRACE then
        continue
      end

      loading[each] = nil
      logger.warn(
        `rig {group.name}'s animation {group.animationId} did not load in {LOAD_GRACE} s, so it follows the sequence's clock: the game's owner must own the animation or have it shared`
      )

      table.remove(loaded, table.find(loaded, each) :: number)
      release(each)

      if each == track then
        state.following = false
        state.speed = 1
      end

      for i, follower in followers do
        if follower.track == each then
          table.remove(followers, i)

          break
        end
      end
    end
  end

  -- on real time: the track, or the play clock's factor, says how far it went
  const function step(deltaTime: number)
    awaitLoads(deltaTime)

    const seconds = deltaTime * clock.factorOf(playClock)
    local hit: { timeline.Mark }

    -- the first reading that is not playing is the last one taken: after a
    -- Stop the track's time runs on through its fade
    if track and state.following then
      reading.time = track.TimePosition
      reading.playing = track.IsPlaying
      reading.speed = track.Speed
      reading.length = track.Length
      reading.looped = track.Looped

      hit = timeline.follow(state, plan, reading, offset, seconds)
    else
      hit = timeline.own(state, plan, seconds)
    end

    -- a reversed track holds every emit still rather than running it backward
    const wanted = math.max(state.speed, 0)

    if wanted ~= speed then
      speed = wanted
      clock.setSpeed(playClock, speed)
    end

    -- a wrap's marks above the frame it landed on are the last lap's
    local wrapped = state.lap ~= lap

    lap = state.lap

    -- each lap moves the rigs along their keys again
    if wrapped then
      upcoming = 1

      for _, rig in byName do
        rig.done = false
      end
    end

    readyAhead()

    follow(wrapped)

    for _, mark in hit do
      if wrapped and mark.frame <= state.frame then
        wrapped = false
        table.insert(pending, LAP)
      end

      table.insert(pending, mark)
    end

    if wrapped then
      table.insert(pending, LAP)
    end

    movement.apply(byName, parts, state.frame)

    -- taken and handed back in compute (a natural end hands it back in the
    -- emit pass, with the play's finish), so with immediate signals the
    -- camera scripts place a handed back camera by the next frame from the
    -- player's own view; handed back from the shake phase, the shot's last
    -- frame held one frame more and the view turned to the shot's (measured
    -- 2026-12-07 in Play tests)
    if drive then
      drive.step(state.frame)
    end

    if state.ended then
      ending = true
    end
  end

  readyAhead()

  -- a play whose step fails ends, rather than holding its copies for good
  compute = scheduler.add("compute", function(deltaTime: number)
    const ok, err = pcall(step, deltaTime)

    if not ok then
      logger.warn(`{data.name} stopped playing: {err}`)
      finish()
    end
  end, 0, nil, false, clock.REAL)

  -- the view written again after the camera scripts and ahead of the
  -- shake's own step, so a shake still lands on top
  if drive then
    framing = scheduler.add("shake", function()
      const ok, err = pcall(drive.restate)

      if not ok then
        logger.warn(`{data.name} stopped playing: {err}`)
        finish()
      end
    end, -1, nil, false, clock.REAL)
  end

  -- in the emit phase, as a loop's ticks are, so a copy's pieces start with
  -- the frame's other emits
  emitting = scheduler.add("emit", function()
    for _, mark in pending do
      if done then
        break
      end

      const ok, err = pcall(fire, mark)

      if not ok then
        logger.warn(`a {mark.kind} at frame {mark.frame} of {data.name} failed to play: {err}`)
      end
    end

    table.clear(pending)

    if ending then
      finish()
    end
  end, 0, nil, false, clock.REAL)

  const handle = {}

  handle.Ended = ended

  function handle.Stop(_: any)
    finish()
  end

  function handle.Clear(_: any)
    finish()

    for env in emits do
      env.Clear()
    end

    table.clear(emits)

    for _, out in live do
      out:Destroy()
    end

    table.clear(live)

    -- a tab that called Clear is running, not waiting, and goes on to its end
    for thread in running do
      if coroutine.status(thread) == "suspended" then
        task.cancel(thread)
      end
    end

    table.clear(running)
    settle()
  end

  function handle.IsPlaying(_: any)
    return not done
  end

  function handle.GetEventSignal(_: any, name: string)
    if type(name) ~= "string" then
      logger.error(`GetEventSignal takes an event's name, not a {typeof(name)}`)
    end

    const signal = signals[name] or GoodSignal.new()

    signals[name] = signal

    return signal
  end

  -- by the rig's name, or the model the game mapped to it
  function handle.SetMovement(_: any, rig: string | Model, given: movement.Movement)
    const isModel = typeof(rig) == "Instance"

    if type(rig) ~= "string" and not isModel then
      logger.error(`SetMovement takes a rig's name or its Model, not a {typeof(rig)}`)
    end

    const checkedMovement = movement.check(given, "SetMovement's movement")
    const character = localCharacter()
    local found = false

    for name, entry in byName do
      if name == rig or (isModel and entry.model == rig) then
        found = true
        movement.set(entry, checkedMovement, character)
      end
    end

    if found then
      return
    end

    if isModel then
      logger.error(`SetMovement: {(rig :: Instance):GetFullName()} is not mapped to a rig of this play`)
    end

    logger.error(`SetMovement: {rig} is not a rig in this sequence`)
  end

  function handle.SetPartMovement(_: any, name: string, given: movement.Movement)
    const checkedMovement = movement.check(given, "SetPartMovement's movement")
    local found = false

    for _, entry in parts do
      if entry.name == name then
        found = true
        movement.set(entry, checkedMovement, nil)
      end
    end

    if not found then
      logger.error(`SetPartMovement: {name} is not a keyed part in this sequence`)
    end
  end

  return table.freeze(handle) :: any
end

-- read and resolved once; every Play lays it out again
function player.new(folder: Instance, host: Host): Sequence
  const read = readOf(folder)
  const sequence = {}

  function sequence.Play(self: any, given: unknown?)
    if self ~= sequence then
      logger.error("Play is a method: call it as sequence:Play(options)")
    end

    return play(read, host, given)
  end

  function sequence.MovementKeys(self: any, rig: string)
    if self ~= sequence then
      logger.error("MovementKeys is a method: call it as sequence:MovementKeys(rig)")
    end

    const data = read.data
    local found: format.Group? = nil

    for _, group in data.groups do
      if group.kind == format.RIG and group.name == rig then
        found = group

        break
      end
    end

    if found == nil then
      logger.error(`MovementKeys: {rig} is not a rig in this sequence`)
    end

    const list: { MovementKey } = {}

    -- sequence seconds: a track's TimePosition at a key is its time less the
    -- rig's start over fps
    for _, key in (found :: format.Group).keys do
      table.insert(list, {
        time = key.frame / data.fps,
        offset = key.value,
        style = key.style,
        direction = key.direction,
      })
    end

    return list
  end

  return table.freeze(sequence) :: any
end

return player
