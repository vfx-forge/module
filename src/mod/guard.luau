local logger = require("@mod/logger")

const guard = {}

-- on for a host whose runtime holds more rights than code that can change
-- what it plays, as the plugin's does beside sandboxed effects. A game never
-- turns it on, so nothing here changes how a game plays
guard.on = false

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
