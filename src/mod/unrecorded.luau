local RunService = game:GetService("RunService")

const unrecorded = {}

-- the child of a service `inst` stands in, nil outside the place
function unrecorded.rootOf(inst: Instance): Instance?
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

      if root ~= nil and root.Archivable then
        root.Archivable = false
        table.insert(flipped, root)
      end
    end
  end

  const ok, err = pcall(write)

  for _, root in flipped do
    root.Archivable = true
  end

  return ok, err
end

return unrecorded
