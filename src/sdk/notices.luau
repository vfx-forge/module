const LIMIT = 32
const TEXT_LIMIT = 400
const NAME_LIMIT = 60
const PATH_LIMIT = 200

-- the leads an author's sentence may open with to say the effect cannot play
const CANNOT = { "cannot play here", "can't play here", "can\u{2019}t play here", "can not play here" }

-- what the logger puts ahead of every message it raises
const LOGGED = "[Forge Emit API]: "

export type Notice = {
  serial: number,
  id: string,
  headline: string,
  body: string,
  path: string,
  ref: Instance?,
  level: "warning" | "error",
}

local notices = {}

notices.LIMIT = LIMIT
notices.TEXT_LIMIT = TEXT_LIMIT
notices.NAME_LIMIT = NAME_LIMIT
notices.PATH_LIMIT = PATH_LIMIT

-- the newest notices, oldest first, LIMIT at most
const list: { Notice } = {}

-- how many notices were ever taken
local taken = 0

-- how many hosts listen; a game never does
local listeners = 0

local function plain(value: any, fallback: string): string
  return if type(value) == "string" then value else fallback
end

-- a text cut at `limit` bytes, never inside a character
local function clipped(text: string, limit: number): string
  if #text <= limit then
    return text
  end

  local cut = string.sub(text, 1, limit)

  -- a character's bytes past the cut leave at most three of it behind
  for _ = 1, 3 do
    if utf8.len(cut) ~= nil then
      break
    end

    cut = string.sub(cut, 1, -2)
  end

  return cut
end

-- a text on one line: every control character a space, runs of space one
local function flat(text: string): string
  const spaced = string.gsub(string.gsub(text, "%c", " "), "%s+", " ")

  return (string.gsub(spaced, "^%s*(.-)%s*$", "%1"))
end

-- a name as a person reads it, so Ground Crack, GroundCrack and ground_crack
-- are one name. only ASCII space and punctuation go, so a name in any other
-- script is still itself, never ""
local function squashed(name: string): string
  return string.lower((string.gsub(name, "[%s%p]", "")))
end

-- a sentence's first letter raised, unless its first word is a name in code
-- such as sdk.lock or a camelCase field
local function capitalized(text: string): string
  const word, after = string.match(text, "^(%l[%l']*)(.?)")

  if word == nil or after ~= "" and string.match(after, "[%s,;]") == nil then
    return text
  end

  return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

-- the lead with a cannot play here at its end taken off, and whether it had one
local function cannotOf(lead: string): (string, boolean)
  const lowered = string.lower(lead)

  for _, phrase in CANNOT do
    if lowered == phrase then
      return "", true
    end

    if string.sub(lowered, -(#phrase + 1)) == ` {phrase}` then
      return string.sub(lead, 1, #lead - #phrase - 1), true
    end
  end

  return lead, false
end

-- an effect's display name as a headline may carry it: on one line, and short
function notices.name(name: any): string
  const shown = clipped(flat(plain(name, "")), NAME_LIMIT)

  return if shown == "" then "?" else shown
end

-- the headline and the words of a warning the effect `name` gave. a lead
-- before the first colon that only names the effect again, by any of `names`,
-- or says it cannot play here, goes into the headline instead. the headline
-- always reads as the effect's, whatever the effect is called
function notices.said(name: string, text: string, names: { string }): (string, string)
  const warned = `{name} warned`
  const known = {}

  for _, each in names do
    const key = if type(each) == "string" then squashed(each) else ""

    if key ~= "" then
      known[key] = true
    end
  end

  const lead, rest = string.match(text, "^([^:]*):%s*(.*)$")

  if lead == nil or rest == nil then
    return warned, capitalized(text)
  end

  const subject, cannot = cannotOf(lead)
  const named = subject == "" or known[squashed(subject)] == true
  const squashedLead = squashed(lead)

  if cannot and named then
    return `{name} can't play here`, capitalized(rest)
  end

  if not cannot and squashedLead ~= "" and known[squashedLead] then
    return warned, capitalized(rest)
  end

  return warned, capitalized(text)
end

-- whether `chunk` is `root` or a module under it, by Studio's dots or a
-- file path's slashes
local function under(chunk: string, root: string): boolean
  const after = string.sub(chunk, #root + 1, #root + 1)

  return string.sub(chunk, 1, #root) == root and (after == "" or after == "." or after == "/" or after == "\\")
end

notices.under = under

-- the headline and the words of the effect `name`'s failure, `text` the first
-- line of its message. an error raised at a line of `source`, the effect's own
-- module, names that line alone; one raised in a module under it names that
-- module too. one raised inside `runtime`, the runtime's own modules, keeps
-- where it was raised at its end, so a bug of the runtime's can be found from
-- a user's Output, but for an sdk refusal, whose place says nothing
function notices.failed(name: string, text: string, source: string?, runtime: string?): (string, string)
  const headline = `{name} failed`
  const chunk, line, said = string.match(text, "^(.-):(%d+): (.*)$")

  if chunk == nil or line == nil or said == nil then
    return headline, capitalized(text)
  end

  -- the logger's prefix on an sdk refusal, and the space it ends a raise with
  local message = string.gsub(said, "%s+$", "")
  const refusal = string.sub(message, 1, #LOGGED) == LOGGED

  if refusal then
    message = string.sub(message, #LOGGED + 1)
  end

  if runtime ~= nil and under(chunk, runtime) then
    if refusal then
      return headline, capitalized(message)
    end

    const where = string.match(chunk, "([^%./\\]+)$") or chunk

    return headline, `{capitalized(message)} (ForgeVFX {where}:{line})`
  end

  if source ~= nil and chunk == source then
    return headline, `Line {line}: {message}`
  end

  if source ~= nil and string.sub(chunk, 1, #source + 1) == `{source}.` then
    return headline, `{string.sub(chunk, #source + 2)} line {line}: {message}`
  end

  const module = string.match(chunk, "([^%./\\]+)$") or chunk

  return headline, `{module} line {line}: {message}`
end

-- the one Output line a notice is logged as, naming where it played
function notices.line(headline: string, path: string, body: string): string
  if body == "" then
    return `{headline} on {path}`
  end

  return `{headline} on {path}. {body}`
end

-- how many notices were ever taken, which a host compares with the last
-- serial it read
function notices.count(): number
  return taken
end

-- a host that shows the notices itself. the answer stops listening, once
-- however often it is called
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
function notices.push(id: any, headline: any, body: any, path: any, ref: any, level: "warning" | "error"): boolean
  if listeners == 0 then
    return false
  end

  taken += 1

  table.insert(
    list,
    table.freeze({
      serial = taken,
      id = clipped(flat(plain(id, "?")), NAME_LIMIT),
      headline = clipped(flat(plain(headline, "?")), TEXT_LIMIT),
      body = clipped(plain(body, ""), TEXT_LIMIT),
      path = clipped(flat(plain(path, "?")), PATH_LIMIT),
      ref = if typeof(ref) == "Instance" then ref else nil,
      level = if level == "error" then "error" else "warning",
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

return table.freeze(notices)
