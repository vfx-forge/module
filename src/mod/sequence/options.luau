const logger = require("@mod/logger")
const format = require("@mod/sequence/format")
const movement = require("@mod/sequence/movement")

export type Rig = { model: Model?, track: AnimationTrack?, movement: movement.Movement, animate: boolean }

-- every rig group and every keyed part's name has an entry, with no model
-- when the game maps none to a rig, and "auto" when it picks no movement
export type Checked = {
  origin: (CFrame | Instance)?,
  camera: boolean,
  rigs: { [string]: Rig },
  parts: { [string]: movement.Movement },
}

const options = {}

const TOP = { origin = true, camera = true, rigs = true, parts = true }
const RIG = { model = true, track = true, movement = true, animate = true }
const PART = { movement = true }

const function describe(value: unknown): string
  return if typeof(value) == "Instance" then (value :: Instance).ClassName else typeof(value)
end

const function isA(value: unknown, class: string): boolean
  return typeof(value) == "Instance" and (value :: Instance):IsA(class)
end

const function keysOf(given: { [any]: any }, known: { [string]: boolean }, where: string, what: string)
  for key in given do
    if not known[key] then
      logger.error(`{where}{key} is not {what}`)
    end
  end
end

const function rigOf(name: string, entry: unknown): Rig
  const where = `rigs.{name}`

  if type(entry) ~= "table" then
    logger.error(`{where} takes a table with the rig's model, not a {describe(entry)}`)
  end

  const given = entry :: { [any]: any }

  keysOf(given, RIG, `{where}.`, "a rig option")

  if given.model == nil then
    logger.error(`{where} has no model: map the rig to the Model that plays it`)
  end

  if not isA(given.model, "Model") then
    logger.error(`{where}.model takes a Model, not a {describe(given.model)}`)
  end

  if given.track ~= nil and not isA(given.track, "AnimationTrack") then
    logger.error(`{where}.track takes an AnimationTrack, not a {describe(given.track)}`)
  end

  if given.animate ~= nil and type(given.animate) ~= "boolean" then
    logger.error(`{where}.animate takes a boolean, not a {describe(given.animate)}`)
  end

  return {
    model = given.model,
    track = given.track,
    movement = movement.check(if given.movement == nil then movement.AUTO else given.movement, `{where}.movement`),
    animate = given.animate ~= false,
  }
end

const function partOf(name: string, entry: unknown): movement.Movement
  const where = `parts.{name}`

  if type(entry) ~= "table" then
    logger.error(`{where} takes a table with the part's movement, not a {describe(entry)}`)
  end

  const given = entry :: { [any]: any }

  keysOf(given, PART, `{where}.`, "a part option")

  return movement.check(if given.movement == nil then movement.AUTO else given.movement, `{where}.movement`)
end

-- read once at Play: a key no level knows, or a rig the sequence lacks,
-- raises naming where, so a typo is never silently ignored
function options.check(data: format.Data, given: unknown): Checked
  if given ~= nil and type(given) ~= "table" then
    logger.error(`Play takes a table of options, not a {describe(given)}`)
  end

  const top = (given or {}) :: { [any]: any }

  keysOf(top, TOP, "", "a Play option")

  const origin = top.origin

  if origin ~= nil and typeof(origin) ~= "CFrame" and typeof(origin) ~= "Instance" then
    logger.error(`origin takes a CFrame or an Instance, not a {describe(origin)}`)
  end

  if top.camera ~= nil and type(top.camera) ~= "boolean" then
    logger.error(`camera takes a boolean, not a {describe(top.camera)}`)
  end

  const rigs = {}
  const parts = {}

  for _, group in data.groups do
    if group.kind == format.RIG then
      rigs[group.name] = { movement = movement.AUTO, animate = true }
    end

    for _, item in group.items do
      if item.kind == format.PART then
        parts[item.name] = movement.AUTO
      end
    end
  end

  if top.rigs ~= nil and type(top.rigs) ~= "table" then
    logger.error(`rigs takes a table of rig names, not a {describe(top.rigs)}`)
  end

  for name, entry in top.rigs or {} do
    if type(name) ~= "string" or rigs[name] == nil then
      logger.error(`rigs.{name} is not a rig in this sequence`)
    end

    rigs[name] = rigOf(name, entry)
  end

  if top.parts ~= nil and type(top.parts) ~= "table" then
    logger.error(`parts takes a table of keyed part names, not a {describe(top.parts)}`)
  end

  for name, entry in top.parts or {} do
    if type(name) ~= "string" or parts[name] == nil then
      logger.error(`parts.{name} is not a keyed part in this sequence`)
    end

    parts[name] = partOf(name, entry)
  end

  return { origin = origin, camera = top.camera ~= false, rigs = rigs, parts = parts }
end

return options
