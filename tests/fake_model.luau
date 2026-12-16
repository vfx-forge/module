const roblox = require("@lune/roblox")

-- lune's Model has no pivot or scale of its own. as measured in Studio, a
-- model's scale counts every model above it (an inner model at 0.5 under an
-- outer one scaled to 3 reads 1.5), and ScaleTo moves the attachments in its
-- parts with it and grows its beams' widths and curves. SCALE holds each
-- model's own share
const SCALE: { [Instance]: number } = {}
const PIVOT: { [Instance]: CFrame } = {}

-- every scale ScaleTo was called with, for a model a spec watches
const CALLS: { [Instance]: { number } } = {}

const fake_model = { scale = SCALE, pivot = PIVOT, calls = CALLS }

const function above(m: Instance): number
  local s = 1
  local at = m.Parent

  while at ~= nil do
    if at.ClassName == "Model" then
      s *= SCALE[at] or 1
    end

    at = at.Parent
  end

  return s
end

roblox.implementMethod("Model", "GetScale", function(m: Instance)
  return (SCALE[m] or 1) * above(m)
end)

roblox.implementMethod("Model", "ScaleTo", function(m: Instance, s: number)
  const was = (SCALE[m] or 1) * above(m)

  if CALLS[m] ~= nil then
    table.insert(CALLS[m], s)
  end

  SCALE[m] = s / above(m)

  for _, inst in m:GetDescendants() do
    if inst:IsA("Attachment") and inst.Parent ~= nil and inst.Parent:IsA("BasePart") then
      const att = inst :: Attachment
      const at = att.CFrame
      att.CFrame = CFrame.new(at.Position * (s / was)) * (at - at.Position)
    elseif inst:IsA("Beam") then
      const beam = inst :: Beam

      beam.Width0 *= s / was
      beam.Width1 *= s / was
      beam.CurveSize0 *= s / was
      beam.CurveSize1 *= s / was
    end
  end
end)

roblox.implementMethod("Model", "GetPivot", function(m: Instance)
  return PIVOT[m] or CFrame.new()
end)

roblox.implementMethod("Model", "PivotTo", function(m: Instance, cf: CFrame)
  PIVOT[m] = cf
end)

return fake_model
