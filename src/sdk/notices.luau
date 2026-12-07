const LIMIT = 32
const TEXT_LIMIT = 400

export type Notice = {
  serial: number,
  id: string,
  name: string,
  path: string,
  ref: Instance?,
  text: string,
  level: "warning" | "error",
}

local notices = {}

notices.LIMIT = LIMIT
notices.TEXT_LIMIT = TEXT_LIMIT

-- how many notices were ever taken, which a host compares with the last
-- serial it read
notices.count = 0

-- the newest notices, oldest first, LIMIT at most
const list: { Notice } = {}

-- how many hosts listen; a game never does, so there a custom effect logs as
-- it always has
local listeners = 0

local function plain(value: any, fallback: string): string
  return if type(value) == "string" then value else fallback
end

-- a text cut at TEXT_LIMIT bytes, never inside a character
local function clipped(text: string): string
  if #text <= TEXT_LIMIT then
    return text
  end

  local cut = string.sub(text, 1, TEXT_LIMIT)

  -- a character's bytes past the cut leave at most three of it behind
  for _ = 1, 3 do
    if utf8.len(cut) ~= nil then
      break
    end

    cut = string.sub(cut, 1, -2)
  end

  return cut
end

-- a host that shows the notices itself; the effects' own warnings then log
-- one short line. the answer stops listening, once however often it is called
function notices.listen(): () -> ()
  listeners += 1

  local stopped = false

  return function()
    if stopped then
      return
    end

    stopped = true
    listeners -= 1

    if listeners == 0 then
      table.clear(list)
    end
  end
end

function notices.listening(): boolean
  return listeners > 0
end

-- a notice kept as plain data while a host listens, the oldest dropped past
-- LIMIT. false, keeping nothing, while none does
function notices.push(id: any, name: any, path: any, ref: any, text: any, level: "warning" | "error"): boolean
  if listeners == 0 then
    return false
  end

  notices.count += 1

  table.insert(
    list,
    table.freeze({
      serial = notices.count,
      id = plain(id, "?"),
      name = plain(name, plain(id, "?")),
      path = plain(path, "?"),
      ref = if typeof(ref) == "Instance" then ref else nil,
      text = clipped(plain(text, "")),
      level = level,
    })
  )

  if #list > LIMIT then
    table.remove(list, 1)
  end

  return true
end

-- the notices taken after `serial`, oldest first
function notices.since(serial: number): { Notice }
  const out = {}

  for _, notice in list do
    if notice.serial > serial then
      table.insert(out, notice)
    end
  end

  return out
end

return notices
