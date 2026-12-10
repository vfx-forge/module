const logger = require("@mod/logger")
const utility = require("@mod/utility")
const registry = require("@mod/registry")

const keys = require("@mod/sequence/keys")
const format = require("@mod/sequence/format")

const FADE_MIN = 0.5
const FADE_MAX = 10

-- the classes whose Enabled draws, lights, shows or runs something by itself
const SWITCHED = {
  "Beam",
  "Fire",
  "Light",
  "Smoke",
  "Trail",
  "Sparkles",
  "Highlight",
  "BaseScript",
  "LayerCollector",
  "ParticleEmitter",
  "ProximityPrompt",
}

const place = {}

-- the longest a held copy fades, which the plugin's preview holds to too
place.FADE_MAX = FADE_MAX

function place.rootOf(model: Instance?): BasePart?
  if model == nil or not model:IsA("Model") then
    return nil
  end

  return model.PrimaryPart or model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- a rig's root at `frame` as its movement keys put it: `home` is where the
-- rig stands before they move it, `toRoot` its pivot's offset to its root
function place.rootAt(home: CFrame, toRoot: CFrame, moves: { keys.key }?, frame: number): CFrame
  const moved = if moves then keys.at(moves, frame) else nil

  return home * (moved or CFrame.identity) * toRoot
end

-- a keyed part at `frame`; every key is measured from `first`, its rig's
-- root at the part's first key
function place.partAt(first: CFrame, list: { keys.key }, frame: number): CFrame
  return keys.world(first, keys.at(list, frame) or CFrame.identity)
end

-- the pivot that sits off `target` as `pivot` sits off `carrier`
function place.carried(target: CFrame, carrier: CFrame, pivot: CFrame): CFrame
  return keys.world(target, carrier:ToObjectSpace(pivot))
end

-- the part or attachment an effect rides
function place.carrierOf(inst: Instance): Instance?
  local at: Instance? = inst

  while at do
    if at:IsA("BasePart") or at:IsA("Attachment") then
      return at
    end

    at = at.Parent
  end

  return nil
end

function place.worldOf(carrier: Instance?): CFrame
  if carrier == nil then
    return CFrame.identity
  end

  return if carrier:IsA("Attachment") then carrier.WorldCFrame else (carrier :: BasePart).CFrame
end

-- where the effect sits in its own model, found again in `rig`. each step of
-- the path is handed to `lend` with what `rig` holds there, if anything, and
-- its answer stands for it
function place.followParent(
  effect: Instance,
  rig: Model?,
  lend: ((step: Instance, parent: Instance, found: Instance?) -> Instance?)?
): Instance?
  if rig == nil or effect:IsDescendantOf(rig) then
    return effect.Parent
  end

  const chain = {}
  local at = effect.Parent

  while at and not at:IsA("Model") do
    table.insert(chain, 1, at)
    at = at.Parent
  end

  if at == nil then
    return nil
  end

  local found: Instance = rig

  for _, step in chain do
    local twin = found:FindFirstChild(step.Name)

    if lend then
      twin = lend(step, found, twin)
    end

    if twin == nil then
      return nil
    end

    found = twin
  end

  return found
end

const function standIn(name: string, at: CFrame, size: Vector3?): Part
  const part = Instance.new("Part")

  part.Name = name
  part.Archivable = false
  part.Anchored = true
  part.Locked = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.Transparency = 1
  part.Size = size or Vector3.one
  part.CFrame = at

  return part
end

-- the copy put where the effect's carrier would be at `target`; answers
-- what the caller parents, the copy or a stand-in part holding it
function place.world(effect: Instance, copy: Instance, target: CFrame): Instance
  const carrier = place.carrierOf(effect)

  if copy:IsA("PVInstance") then
    copy:PivotTo(place.carried(target, place.worldOf(carrier), (effect :: PVInstance):GetPivot()))

    return copy
  end

  if copy:IsA("Attachment") then
    const part = standIn(effect.Name, target)

    copy.Parent = part
    copy.WorldCFrame = target

    return part
  end

  const size = if carrier and carrier:IsA("BasePart") then carrier.Size else nil
  const part = standIn(effect.Name, target, size)

  if carrier and carrier:IsA("Attachment") then
    const point = Instance.new("Attachment")

    point.Name = carrier.Name
    point.Archivable = false
    point.Parent = part
    copy.Parent = point
  else
    copy.Parent = part
  end

  return part
end

-- an old mesh's copy keeps the EmitDuration window the loop's tag gave it
const function untag(inst: Instance)
  for _, tag in inst:GetTags() do
    if tag == utility.ENABLED_VFX_TAG then
      utility.untag(inst, registry.of(inst))
    elseif string.sub(tag, 1, #format.ITEM_PREFIX) == format.ITEM_PREFIX then
      inst:RemoveTag(tag)
    end
  end
end

-- a copy wearing none of its item's tags, so a lookup by tag still finds
-- only the original, and nothing in it loops by itself
function place.quiet(copy: Instance)
  untag(copy)

  for _, inst in copy:GetDescendants() do
    untag(inst)
  end
end

-- whether anything in `effect` has something to prepare, which a host asks
-- before it makes a copy to prepare
function place.prepares(effect: Instance): boolean
  if not registry.prepares() then
    return false
  end

  const module = registry.of(effect)

  if module ~= nil and module.prepare ~= nil then
    return true
  end

  for _, hit in registry.scan(effect, module) do
    if hit.effect ~= nil and hit.effect.prepare ~= nil then
      return true
    end
  end

  return false
end

-- what shows, sounds, collides or runs from an instance by itself, taken off
-- it. a part is held where it was placed, out of every query, touch and
-- collision, so nothing in the place meets it and no cast finds it
const function still(inst: Instance)
  const target = inst :: any

  if inst:IsA("BasePart") then
    target.Anchored = true
    target.CanCollide = false
    target.CanTouch = false
    target.CanQuery = false
    target.LocalTransparencyModifier = 1

    return
  end

  if inst:IsA("Decal") then
    target.LocalTransparencyModifier = 1

    return
  end

  -- one that plays as it is removed would sound as the copy goes
  if inst:IsA("Sound") then
    target.Playing = false
    target.PlayOnRemove = false

    return
  end

  for _, class in SWITCHED do
    if inst:IsA(class) then
      target.Enabled = false

      return
    end
  end
end

-- a placed copy cut down to what a prepare reads: each instance with
-- something to prepare, what it holds and what holds it, where the copy was
-- placed and with its own attributes and tags. the copy stands in the world
-- ahead of the clip's own only to be prepared, so nothing of it may show,
-- sound, play, collide or be found by a cast: what is kept is stilled, an
-- instance that prepares included, so a prepare that reads an engine Enabled
-- off its copy reads false. called once the copy is placed, since a model is
-- pivoted by parts this takes out, and before it is parented, so nothing of
-- it runs first
function place.bare(copy: Instance)
  const module = registry.of(copy)
  const kept: { [Instance]: boolean } = {}

  const function keep(inst: Instance)
    kept[inst] = true

    for _, below in inst:GetDescendants() do
      kept[below] = true
    end

    local above = inst

    while above ~= copy do
      above = above.Parent :: Instance
      kept[above] = true
    end
  end

  if module ~= nil and module.prepare ~= nil then
    keep(copy)
  end

  for _, hit in registry.scan(copy, module) do
    if hit.effect ~= nil and hit.effect.prepare ~= nil then
      keep(hit.instance)
    end
  end

  kept[copy] = true

  for _, inst in copy:GetDescendants() do
    if not kept[inst] and inst.Parent ~= nil then
      inst:Destroy()
    end
  end

  for inst in kept do
    still(inst)
  end
end

-- how long a held copy takes to fade once switched off, in seconds: the
-- longest lifetime of the emitters in it, itself included, as their
-- TimeScale runs it. one at a TimeScale of 0 never ages and is not waited for
function place.fadeOf(copy: Instance): number
  const list = copy:GetDescendants()

  local longest = FADE_MIN

  table.insert(list, copy)

  for _, inst in list do
    if inst:IsA("ParticleEmitter") and inst.TimeScale > 0 then
      longest = math.max(longest, inst.Lifetime.Max / inst.TimeScale)
    end
  end

  return math.min(longest, FADE_MAX)
end

const function modelOrigin(model: Model): CFrame
  const root = place.rootOf(model)

  return if root then root.CFrame else model:GetPivot()
end

-- the point a sequence is laid out from, read once: the given CFrame or
-- instance, else the main rig's root, else none
function place.originOf(given: (CFrame | Instance)?, main: Model?): CFrame?
  if typeof(given) == "CFrame" then
    return given
  end

  if typeof(given) == "Instance" then
    if given:IsA("Model") then
      return modelOrigin(given)
    end

    if given:IsA("BasePart") then
      return given.CFrame
    end

    if given:IsA("Attachment") then
      return given.WorldCFrame
    end
  end

  if given ~= nil then
    const what = if typeof(given) == "Instance" then given.ClassName else typeof(given)

    logger.error(`origin takes a CFrame, Model, BasePart or Attachment, not a {what}`)
  end

  return if main then modelOrigin(main) else nil
end

-- where a rig stands before its keys move it: the origin times its rest,
-- or where its model stands for a sequence written with no rest
function place.spotOf(origin: CFrame, rest: CFrame?, model: Model?): CFrame
  if rest then
    return origin * rest
  end

  return if model then model:GetPivot() else origin
end

-- a rig's home measured from the origin, as an export writes it
function place.restOf(origin: CFrame, home: CFrame): CFrame
  return origin:ToObjectSpace(home)
end

return place
