const logger = require("@mod/logger")
const format = require("@mod/sequence/format")

export type Rig = { model: Model?, track: AnimationTrack? }

-- every rig group of the sequence has an entry, with no model when the game
-- maps none to it
export type Checked = { origin: (CFrame | Instance)?, rigs: { [string]: Rig } }

const options = {}

const TOP = { origin = true, rigs = true }
const RIG = { model = true, track = true }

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

  return { model = given.model, track = given.track }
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

  const rigs = {}

  for _, group in data.groups do
    if group.kind == format.RIG then
      rigs[group.name] = {}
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

  return { origin = origin, rigs = rigs }
end

return options
