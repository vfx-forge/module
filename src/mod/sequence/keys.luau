const ease = require("@mod/sequence/ease")

export type key = {
  frame: number,
  value: CFrame,
  style: string,
  direction: string,
}

const keys = {}

function keys.at(list: { key }, frame: number): CFrame?
  const first = list[1]

  if not first then
    return nil
  end

  if frame <= first.frame then
    return first.value
  end

  for i = 2, #list do
    const b = list[i]

    if frame < b.frame then
      const a = list[i - 1]
      const alpha = (frame - a.frame) / (b.frame - a.frame)

      return a.value:Lerp(b.value, ease.value(a.style, a.direction, alpha))
    end
  end

  return list[#list].value
end

function keys.relative(root: CFrame, world: CFrame): CFrame
  return root:ToObjectSpace(world)
end

function keys.world(root: CFrame, relative: CFrame): CFrame
  return root * relative
end

return keys
