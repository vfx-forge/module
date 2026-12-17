local RunService = game:GetService("RunService")

const logger = require("@mod/logger")

-- the roots that refused a flip, and those that refused it back, warned of
-- once each
const REFUSED: { [Instance]: true } = setmetatable({}, { __mode = "k" }) :: any
const UNRESTORED: { [Instance]: true } = setmetatable({}, { __mode = "k" }) :: any

const unrecorded = {}

-- the child of a service `inst` stands in, the service itself when `inst`
-- is one (an animator under Lighting drives Lighting), nil outside the place.
-- a service's Archivable keeps its own writes out of the history as well
-- (measured 2026-12-17: ClockTime written with Lighting not Archivable never
-- came back on undo, and written with it Archivable folded into the next step)
function unrecorded.rootOf(inst: Instance): Instance?
  if inst.Parent == game then
    return inst
  end

  local at = inst

  while true do
    const parent = at.Parent

    if parent == nil or parent == game then
      return nil
    end

    if parent.Parent == game then
      return at
    end

    at = parent
  end
end

-- `write` run with every place child it writes in not Archivable: Studio's
-- history records no write made under an instance that is not Archivable, so
-- an editor preview leaves no undo step and nothing of its own to fold into
-- the next one. a running game has no history to keep out of. answers what
-- pcall answers
function unrecorded.write(within: { Instance }, write: () -> ()): (boolean, any)
  const flipped: { Instance } = {}

  if not RunService:IsRunning() then
    for _, inst in within do
      const root = unrecorded.rootOf(inst)

      if root == nil or not root.Archivable then
        continue
      end

      -- a root that refuses the flip is written as before, into the history
      const turned, why = pcall(function()
        (root :: Instance).Archivable = false
      end)

      if turned then
        table.insert(flipped, root)
      elseif REFUSED[root] == nil then
        REFUSED[root] = true
        logger.warn(`{root:GetFullName()} refused Archivable, so writes under it enter the undo history: {why}`)
      end
    end
  end

  const ok, err = pcall(write)

  -- a root left unarchivable drops out of the next save, so a refused put
  -- back is warned of too
  for _, root in flipped do
    const restored, why = pcall(function()
      root.Archivable = true
    end)

    if not restored and UNRESTORED[root] == nil then
      UNRESTORED[root] = true
      logger.warn(`{root:GetFullName()} refused Archivable back, so it may be left out of the next save: {why}`)
    end
  end

  return ok, err
end

return unrecorded
