const keys = require("@mod/sequence/keys")

export type Item = { [string]: any, inst: Folder, kind: string, name: string, order: number }

export type Group = {
  [string]: any,
  inst: Folder,
  kind: string,
  name: string,
  tag: string?,
  animation: string?,
  animationId: number?,
  start: number,
  rest: CFrame?,
  keys: { keys.key },
  items: { Item },
}

export type Data = {
  inst: Folder,
  name: string,
  fps: number,
  length: number,
  runtime: string?,
  needs: { string },
  groups: { Group },
}

export type Refusal = {
  why: "unversioned" | "newer" | "needs",
  version: number?,
  need: string?,
  runtime: string?,
}

const format = {}

format.VERSION = 1
format.FPS = 60
format.SEQUENCE_TAG = "VFXForgeSequence"
format.ITEM_PREFIX = "VFXForgeItem_"
format.SAVES = "ForgeAnimSaves"
format.EVENTS = "Events"
format.EFFECTS = "Effects"

-- the sequence folder's attribute holding its baked camera path
format.CAMERA_TRACK = "camera_track"

-- the attribute that marks a Model under Effects as a rig's stand-in, apart
-- from one standing in for any other model of the same name
format.RIG_HOLDER = "VFXForgeRig"

format.RIG = "rig"
format.WORLD = "world"

format.CLIP = "clip"
format.EVENT = "event"
format.PART = "part"
format.UNKNOWN = "unknown"

format.FOLLOW = "follow"
format.ATTACH_WORLD = "world"
format.CAMERA = "camera"

format.EMIT = "emit"
format.HOLD = "hold"

format.DEFAULT_STYLE = "Linear"
format.DEFAULT_DIRECTION = "Out"

-- the need a refusal names when the needs attribute is not a string
format.MALFORMED = "<malformed>"

-- the needs this reader plays; one it does not list refuses the folder
format.KNOWN = {} :: { [string]: true }

const function attrOr(inst: Instance, name: string, default: any): any
  const value = inst:GetAttribute(name)

  return if value == nil then default else value
end

function format.orderOf(row: Instance): number
  const order = row:GetAttribute("order")

  if type(order) == "number" and order == order and math.abs(order) ~= math.huge then
    return order
  end

  return math.huge
end

function format.rows(parent: Instance, inSequence: boolean): { Folder }
  const found = {}

  for _, child in parent:GetChildren() do
    if child:IsA("Folder") and not (inSequence and child.Name == format.SAVES) then
      table.insert(found, child)
    end
  end

  -- stable on equal orders, so a hand edited place still reads the same twice
  const index = {}

  for i, row in found do
    index[row] = i
  end

  table.sort(found, function(a: Folder, b: Folder)
    const orderA, orderB = format.orderOf(a), format.orderOf(b)

    if orderA ~= orderB then
      return orderA < orderB
    end

    return index[a] < index[b]
  end)

  return found
end

-- a keyed part's keys, or a rig group's own movement: CFrameValues named
-- for their frames, beside the group's rows
function format.keysOf(row: Instance): { keys.key }
  const list = {}

  for _, child in row:GetChildren() do
    const frame = if string.match(child.Name, "^%d+$") then tonumber(child.Name) else nil

    if frame and child:IsA("CFrameValue") then
      table.insert(list, {
        frame = frame,
        value = child.Value,
        style = attrOr(child, "style", format.DEFAULT_STYLE),
        direction = attrOr(child, "direction", format.DEFAULT_DIRECTION),
      })
    end
  end

  table.sort(list, function(a, b)
    return a.frame < b.frame
  end)

  return list
end

-- the uploaded animation's asset id: a number, or digits with an optional
-- rbxassetid:// before them
const function animationIdOf(value: unknown): number?
  const digits = if type(value) == "string"
    then string.match(value, "^rbxassetid://(%d+)$") or string.match(value, "^(%d+)$")
    else nil
  const id = if type(value) == "number" then value elseif digits then tonumber(digits) else nil

  if id == nil or id < 1 or id ~= math.floor(id) or id == math.huge then
    return nil
  end

  return id
end

const function readItem(row: Folder): Item
  const kind = row:GetAttribute("kind")
  const item = { inst = row, kind = kind, name = row.Name, order = attrOr(row, "order", 0) }

  if kind == format.CLIP then
    item.tag = attrOr(row, "tag", "")
    item.frame = attrOr(row, "frame", 0)
    item.attach = attrOr(row, "attach", format.FOLLOW)
    item.offset = row:GetAttribute("offset")
    item.mode = attrOr(row, "mode", format.EMIT)
    item.ending = row:GetAttribute("ending")
  elseif kind == format.EVENT then
    item.frame = attrOr(row, "frame", 0)
    item.key = row:GetAttribute("key")
  elseif kind == format.PART then
    item.tag = attrOr(row, "tag", "")
    item.keys = format.keysOf(row)
  else
    item.kind = format.UNKNOWN
  end

  return item
end

const function readGroup(row: Folder): Group
  const kind = row:GetAttribute("kind")

  if kind ~= format.RIG and kind ~= format.WORLD then
    return {
      inst = row,
      kind = format.UNKNOWN,
      name = row.Name,
      start = 0,
      keys = {},
      items = {},
    }
  end

  const items = {}

  for _, itemRow in format.rows(row, false) do
    table.insert(items, readItem(itemRow))
  end

  const rest = row:GetAttribute("rest")

  return {
    inst = row,
    kind = kind,
    name = row.Name,
    tag = row:GetAttribute("tag"),
    animation = row:GetAttribute("animation"),
    animationId = if kind == format.RIG then animationIdOf(row:GetAttribute("animation_id")) else nil,
    start = attrOr(row, "start", 0),
    rest = if kind == format.RIG and typeof(rest) == "CFrame" then rest else nil,
    keys = if kind == format.RIG then format.keysOf(row) else {},
    items = items,
  }
end

function format.read(folder: Folder): (Data?, Refusal?)
  const version = folder:GetAttribute("version")
  const runtime = folder:GetAttribute("runtime")

  if type(version) ~= "number" then
    return nil, { why = "unversioned", runtime = runtime }
  end

  if version > format.VERSION then
    return nil, { why = "newer", version = version, runtime = runtime }
  end

  const needs = {}
  const stated = folder:GetAttribute("needs")

  if stated ~= nil and type(stated) ~= "string" then
    return nil, { why = "needs", need = format.MALFORMED, runtime = runtime }
  end

  if stated then
    for need in string.gmatch(stated, "[%w_]+") do
      if not format.KNOWN[need] then
        return nil, { why = "needs", need = need, runtime = runtime }
      end

      table.insert(needs, need)
    end
  end

  const groups = {}

  for _, row in format.rows(folder, true) do
    table.insert(groups, readGroup(row))
  end

  return {
    inst = folder,
    name = folder.Name,
    fps = attrOr(folder, "fps", format.FPS),
    length = attrOr(folder, "length", 0),
    runtime = if type(runtime) == "string" then runtime else nil,
    needs = needs,
    groups = groups,
  }
end

return format
