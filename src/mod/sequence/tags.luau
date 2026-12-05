const tags = {}

-- the folder Studio keeps its sequences in, which is no export
tags.HOME = "VFXForgeSequences"

const function pick(found: { Instance }): (Instance?, number)
  return if #found == 1 then found[1] else nil, #found
end

-- the one instance wearing `tag` in the first scope that holds any, else
-- the one `tagged` answers, with how many were found where it looked last
function tags.resolve(tag: string, scopes: { Instance }, tagged: (string) -> { Instance }): (Instance?, number)
  for _, scope in scopes do
    const found = {}

    for _, inst in scope:GetDescendants() do
      if inst:HasTag(tag) then
        table.insert(found, inst)
      end
    end

    if #found > 0 then
      return pick(found)
    end
  end

  return pick(tagged(tag))
end

-- where a row's instance is looked up before the whole place: the export
-- the sequence sits in, and for a row in a rig's group, that rig first,
-- since a copied rig carries the tags of its effects and parts with it
function tags.scopesOf(sequence: Instance, rig: Instance?): { Instance }
  const scopes = {}
  const parent = sequence.Parent

  if rig then
    table.insert(scopes, rig)
  end

  if parent and parent.Name ~= tags.HOME and (parent:IsA("Folder") or parent:IsA("Model")) then
    table.insert(scopes, parent)
  end

  return scopes
end

return tags
