const logger = require("@mod/logger")

const keys = require("@mod/sequence/keys")
const place = require("@mod/sequence/place")

-- the game's own move toward `target`, the pivot the keys want at `frame`;
-- `last` is true on the first call at or past the last key, once a play and
-- once a lap on a looped track
export type Mover = (model: Instance, target: CFrame, frame: number, last: boolean) -> ()

export type Movement = "auto" | "none" | Mover

export type Kind = "rig" | "part"

export type Rig = {
  kind: "rig",
  model: Model?,
  spot: CFrame,
  toRoot: CFrame,
  keys: { keys.key },
  movement: Movement,
  write: Mover?,
  done: boolean,
}

-- a keyed part row; its clone, and the root its keys are measured from, exist
-- only while it is out
export type Part = {
  kind: "part",
  name: string,
  clone: Instance?,
  first: CFrame?,
  keys: { keys.key },
  movement: Movement,
  write: Mover?,
  done: boolean,
}

const movement = {}

movement.AUTO = "auto" :: "auto"
movement.NONE = "none" :: "none"

const function pivotTo(model: Instance, target: CFrame)
  (model :: PVInstance):PivotTo(target)
end

const function lastAt(list: { keys.key }, frame: number): boolean
  const final = list[#list]

  return final == nil or frame >= final.frame
end

function movement.check(value: unknown, where: string): Movement
  if value ~= movement.AUTO and value ~= movement.NONE and type(value) ~= "function" then
    const what = if type(value) == "string" then `"{value}"` else `a {typeof(value)}`

    logger.error(`{where} takes "auto", "none" or a function, not {what}`)
  end

  return value :: Movement
end

-- "auto" writes only where this client's write holds: a keyed part's clone,
-- the local character, or a model whose root is anchored. any other model
-- is left to its owner, whose next update would undo the write
function movement.writer(target: Instance?, given: Movement, localCharacter: Model?, kind: Kind): Mover?
  if target == nil or given == movement.NONE then
    return nil
  end

  if type(given) == "function" then
    return given
  end

  if kind == "part" or target == localCharacter then
    return pivotTo
  end

  const root = place.rootOf(target)

  return if root and root.Anchored then pivotTo else nil
end

-- the root effects are placed from: a model the game moves itself is read
-- where it stands, else the keys say where it is
function movement.rootAt(rig: Rig, frame: number): CFrame
  if rig.movement == movement.NONE then
    const root = place.rootOf(rig.model)

    if root then
      return root.CFrame
    end
  end

  return place.rootAt(rig.spot, rig.toRoot, rig.keys, frame)
end

-- a write that throws, the game's own Mover most likely, leaves its rig or
-- part on "none" for the rest of the play rather than ending the play
const function move(entry: Rig | Part, name: string, target: Instance, at: CFrame, frame: number)
  const ok, err = pcall(entry.write :: Mover, target, at, frame, entry.done)

  if ok then
    return
  end

  const what = if entry.kind == "rig" then "rig" else "keyed part"

  entry.movement = movement.NONE
  entry.write = nil
  logger.warn(`{what} {name}'s movement failed, so it is on "none" for the rest of the play: {err}`)
end

-- each rig and each part out, not yet past its last key, moved toward where
-- the keys want it at `frame`. a rig with no keys is never moved, so a
-- character keeps its own place and facing
function movement.apply(rigs: { [string]: Rig }, parts: { Part }, frame: number)
  for name, rig in rigs do
    const model = rig.model

    if rig.write == nil or model == nil or rig.done or #rig.keys == 0 then
      continue
    end

    rig.done = lastAt(rig.keys, frame)
    move(rig, name, model, rig.spot * (keys.at(rig.keys, frame) or CFrame.identity), frame)
  end

  for _, part in parts do
    const clone, first = part.clone, part.first

    if part.write == nil or clone == nil or first == nil or part.done then
      continue
    end

    part.done = lastAt(part.keys, frame)
    move(part, part.name, clone, place.partAt(first, part.keys, frame), frame)
  end
end

-- from the next apply; a switch owes nothing to the movement it leaves, and
-- one after the last key moves nothing
function movement.set(entry: Rig | Part, given: Movement, localCharacter: Model?)
  const target = if entry.kind == "rig" then entry.model else entry.clone

  entry.movement = given
  entry.write = movement.writer(target, given, localCharacter, entry.kind)
end

-- a keyed part's clone put out at `frame`, every key measured from `first`;
-- on "none" it stays at its first key
function movement.out(part: Part, clone: Instance, first: CFrame, frame: number)
  const firstKey = part.keys[1]
  const at = if part.movement == movement.NONE and firstKey then firstKey.frame else frame

  part.clone = clone
  part.first = first
  part.done = false
  movement.set(part, part.movement, nil)
  pivotTo(clone, place.partAt(first, part.keys, at))
end

return movement
