const animate = {}

-- the Humanoid's, else the AnimationController's, made under it when it has none
function animate.animatorOf(model: Model): Animator?
  const holder = model:FindFirstChildOfClass("Humanoid") or model:FindFirstChildOfClass("AnimationController")

  if holder == nil then
    return nil
  end

  const found = holder:FindFirstChildOfClass("Animator")

  if found then
    return found
  end

  const made = Instance.new("Animator")

  made.Parent = holder

  return made
end

function animate.load(model: Model, id: number): AnimationTrack?
  const animator = animate.animatorOf(model)

  if animator == nil then
    return nil
  end

  const animation = Instance.new("Animation")

  animation.AnimationId = `rbxassetid://{id}`

  return animator:LoadAnimation(animation)
end

return animate
