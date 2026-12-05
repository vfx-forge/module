const logger = require("@mod/logger")

export type Tab = { name: string, line: number, run: () -> () }

export type Entries = { [string]: { Tab } }

const event_code = {}

-- a thrown value as text; a table's __tostring is the code's own and may throw
const function textOf(value: any)
  if type(value) == "string" then
    return value
  end

  const ok, text = pcall(tostring, value)

  return if ok and type(text) == "string" then text else `a thrown {typeof(value)}`
end

-- the line inside a tab whose first line sits on the module's line `first`
function event_code.line(message: string, first: number): number?
  const at = tonumber(string.match(message, ":(%d+):"))

  if at == nil or at < first then
    return nil
  end

  return at - first + 1
end

-- the warning for an error a tab raised: a line only when the error names the
-- events module itself, never a module the code called into
function event_code.warning(tab: Tab, event: string, thrown: any): string
  const message = textOf(thrown)
  const source = debug.info(tab.run, "s")
  const head = `Event "{event}" ({tab.name})`

  if source == nil or string.sub(message, 1, #source) ~= source then
    return `{head}: {message}`
  end

  -- the module's own name ends at the line: Events.Helper or Events2 only
  -- share its prefix
  const rest = string.sub(message, #source + 1)
  const line = if string.match(rest, "^:%d+:") then event_code.line(rest, tab.line) else nil

  if line == nil then
    return `{head}: {message}`
  end

  const bare = string.gsub(rest, "^:%d+: ", "")

  return `{head} line {line}: {bare}`
end

function event_code.load(module: ModuleScript): (Entries?, string?)
  const ok, entries = pcall(require, module)

  if not ok then
    return nil, textOf(entries)
  end

  if type(entries) ~= "table" then
    return nil, `it returned a {typeof(entries)}, not a table of events`
  end

  return entries, nil
end

-- on a thread of its own, so a tab that waits never holds the next
function event_code.run(tab: Tab, event: string): thread
  return task.spawn(function()
    xpcall(tab.run, function(thrown: any)
      logger.warn(event_code.warning(tab, event, thrown))
    end)
  end)
end

return event_code
