local logger = require("@mod/logger")

-- never written for a guarded host, whatever the engine says of them: where
-- an instance sits and runs, and what code it holds
const NEVER = table.freeze({
  Parent = true,
  Source = true,
  Sandboxed = true,
  Capabilities = true,
  LinkedSource = true,
})

const guard = {}

-- on for a host whose runtime holds more rights than code that can change
-- what it plays, as the plugin's does beside sandboxed effects. A game never
-- turns it on, so nothing here changes how a game plays
guard.on = false

-- the capabilities every writer a guarded host runs beside holds, as a
-- SecurityCapabilities: the runtime writes no property whose write needs one
-- outside it. nil while the guard is off
guard.rights = nil :: any

-- what the guard reaches the engine through, which a spec stands in
guard.engine = {
  -- each property of `class` to the capabilities a write of it needs, read
  -- for `rights` so a sandboxed thread that asks first is told what the
  -- plugin's would be; nil when the engine cannot describe the class
  writes = function(class: string, rights: any): { [string]: any }?
    const ok, writes = pcall(function()
      const found = game:GetService("ReflectionService"):GetPropertiesOfClass(class, { Security = rights })
      const out = {}

      for _, property in found do
        const permits = property.Permits

        if permits ~= nil and permits.Write ~= nil then
          out[property.Name] = permits.Write
        end
      end

      return out
    end)

    return if ok then writes else nil
  end,

  -- the set a host that names none guards with: Basic, which every script
  -- outside a sandbox holds
  basic = function()
    -- selene: allow(undefined_variable)
    return SecurityCapabilities.new(Enum.SecurityCapability.Basic)
  end,
}

-- each class's write capabilities, as the engine they were read from told.
-- a class the engine could not describe is asked again at its next write
const Writes: { [string]: { [string]: any } } = {}

local readFrom = guard.engine

-- turns the guard on for writers holding `rights` at least, Basic when nil.
-- once on, it stays on with the set it was first given
function guard.engage(rights: any?)
  if guard.on then
    return
  end

  guard.rights = if rights ~= nil then rights else guard.engine.basic()
  guard.on = true
end

-- whether the runtime may write `obj`'s `name` for whatever asked it to: a
-- guarded host writes only what its least rights may, and nothing of a
-- script. nil while the engine cannot describe the class, which refuses the
-- write and is asked again at the next, so only a true or false may be kept
function guard.verdict(obj: any, name: string): boolean?
  if not guard.on or typeof(obj) ~= "Instance" then
    return true
  end

  if NEVER[name] or obj:IsA("LuaSourceContainer") then
    return false
  end

  if readFrom ~= guard.engine then
    readFrom = guard.engine
    table.clear(Writes)
  end

  const class = obj.ClassName
  local writes = Writes[class]

  if writes == nil then
    writes = guard.engine.writes(class, guard.rights)

    if writes == nil then
      return nil
    end

    Writes[class] = writes
  end

  const needs = (writes :: { [string]: any })[name]

  return needs ~= nil and guard.rights:Contains(needs)
end

function guard.writable(obj: any, name: string): boolean
  return guard.verdict(obj, name) == true
end

-- false when `inst` is left sandboxed
const function unsandboxed(inst: Instance): boolean
  return pcall(function()
    if (inst :: any).Sandboxed then
      (inst :: any).Sandboxed = false
    end
  end)
end

-- `copy` with no script in it and nothing in it sandboxed, before anything
-- parents it: a copy leaves every sandbox its source sat in, so a script in
-- it would run with the rights of wherever it lands, and a sandboxed instance
-- is one a sandbox may parent a script into. A copy that is a script itself
-- is refused
function guard.strip<T>(copy: T & Instance): T
  if copy:IsA("LuaSourceContainer") then
    copy:Destroy()
    logger.error(`{copy.ClassName} {copy.Name} is a script, which is never copied`)
  end

  for _, inst in copy:GetDescendants() do
    if inst:IsA("LuaSourceContainer") or not unsandboxed(inst) then
      inst:Destroy()
    end
  end

  if not unsandboxed(copy) then
    copy:Destroy()
    logger.error(`{copy.Name} stays sandboxed, so it is never copied`)
  end

  return copy
end

-- `copy` stripped for a guarded host, and as it is otherwise
function guard.disarm<T>(copy: T & Instance): T
  if guard.on then
    guard.strip(copy)
  end

  return copy
end

return guard
