local logger = require("@mod/logger")
const unrecorded = require("@mod/unrecorded")

-- what one frame's shake changed on a target, to put back once the frame is
-- drawn: the frame the target stood at, the frame it read back after the
-- write, and for a pivot the CFrame each assembly root and each pivot of its
-- own stood at, written back as read so a shake leaves no float drift
type Placed = {
  base: CFrame,
  written: CFrame,
  roots: { BasePart }?,
  frames: { CFrame }?,
  pivots: { Model }?,
  worlds: { CFrame }?,
}

const shake_target = {}

-- every target holding a shake right now, from its write until the next undo
const placed: { [Instance]: Placed } = {}

-- `write` run quietly: a shake in the editor leaves Studio's history alone
const function quietly(within: { Instance }, write: () -> ())
  const ok, err = unrecorded.write(within, write)

  if not ok then
    logger.warn(`a shake could not move its target: {err}`)
  end
end

-- the frame back under what somebody else wrote over the shake since: one
-- that still reads back the shake's own write goes back to where it stood
-- exactly, and one moved since keeps that move, less the shake under it, so
-- a move made relative to where the target stood never builds on a shake
function shake_target.unshaken(base: CFrame, written: CFrame, current: CFrame): CFrame
  if current == written then
    return base
  end

  return base * written:Inverse() * current
end

-- the offset one shake's position and rotation make, as the camera takes it
function shake_target.offset(position: Vector3, rotation: Vector3): CFrame
  return CFrame.new(position) * CFrame.Angles(rotation.X, rotation.Y, rotation.Z)
end

-- an attachment, a bone among them, moves within its parent; a model or a
-- part moves through its pivot. the Workspace is a model and Terrain a part,
-- neither of which a shake moves
function shake_target.kind(inst: Instance): ("attachment" | "pivot")?
  if inst.Parent == game or inst:IsA("Terrain") then
    return nil
  end

  if inst:IsA("Attachment") then
    return "attachment"
  end

  if inst:IsA("PVInstance") then
    return "pivot"
  end

  return nil
end

-- the frame of each assembly root a pivot move reaches, and each model pivot
-- under it that stands on its own. a root's parts follow it exactly as they
-- were read, welded or not, so writing the roots back puts every part back
const function snapshot(target: PVInstance): Placed
  const roots: { BasePart } = {}
  const frames: { CFrame } = {}
  const pivots: { Model } = {}
  const worlds: { CFrame } = {}
  const seen: { [BasePart]: boolean } = {}

  local function take(inst: Instance)
    if inst:IsA("BasePart") then
      const root = inst.AssemblyRootPart or inst

      if not seen[root] then
        seen[root] = true
        table.insert(roots, root)
        table.insert(frames, root.CFrame)
      end
    elseif inst:IsA("Model") and inst.PrimaryPart == nil then
      table.insert(pivots, inst)
      table.insert(worlds, inst.WorldPivot)
    end
  end

  take(target)

  if target:IsA("Model") then
    for _, inst in target:GetDescendants() do
      take(inst)
    end
  end

  return {
    base = target:GetPivot(),
    written = CFrame.identity,
    roots = roots,
    frames = frames,
    pivots = pivots,
    worlds = worlds,
  }
end

const function restore(target: Instance, held: Placed)
  if target:IsA("Attachment") then
    target.CFrame = shake_target.unshaken(held.base, held.written, target.CFrame)

    return
  end

  const pv = target :: PVInstance
  const current = pv:GetPivot()

  if current ~= held.written then
    pv:PivotTo(shake_target.unshaken(held.base, held.written, current))

    return
  end

  const roots = held.roots :: { BasePart }
  const frames = held.frames :: { CFrame }
  const pivots = held.pivots :: { Model }
  const worlds = held.worlds :: { CFrame }

  for i, root in roots do
    root.CFrame = frames[i]
  end

  for i, model in pivots do
    model.WorldPivot = worlds[i]
  end
end

-- the place children one frame's write reaches
const function reach(target: Instance, held: Placed?): { Instance }
  const within = { target }

  if held ~= nil and held.roots ~= nil then
    for _, root in held.roots do
      table.insert(within, root)
    end
  end

  return within
end

-- `target` moved by `offset` from where it stands, in its own space, until
-- the next lift. a shake still on it from a frame no lift reached comes off
-- first
function shake_target.place(target: Instance, offset: CFrame)
  shake_target.lift(target)

  const kind = shake_target.kind(target)

  if kind == nil then
    return
  end

  if kind == "attachment" then
    const attachment = target :: Attachment
    const base = attachment.CFrame

    quietly({ target }, function()
      attachment.CFrame = base * offset
      placed[target] = { base = base, written = attachment.CFrame }
    end)

    return
  end

  const pv = target :: PVInstance
  const held = snapshot(pv)

  quietly(reach(target, held), function()
    pv:PivotTo(held.base * offset)
    held.written = pv:GetPivot()
    placed[target] = held
  end)
end

-- the shake taken back off `target`, if one is on it
function shake_target.lift(target: Instance)
  const held = placed[target]

  if held == nil then
    return
  end

  placed[target] = nil

  quietly(reach(target, held), function()
    restore(target, held)
  end)
end

-- every target's shake taken back off, as soon as the frame it was drawn in
-- is drawn
function shake_target.liftAll()
  if next(placed) == nil then
    return
  end

  for target in placed do
    shake_target.lift(target)
  end
end

-- whether a shake is on `target` right now
function shake_target.holds(target: Instance): boolean
  return placed[target] ~= nil
end

return shake_target
