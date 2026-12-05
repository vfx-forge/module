const Players = game:GetService("Players")

export type Owner = "local" | "other"

const animate = {}

-- whose character the model is, if a player's
function animate.ownerOf(model: Model): Owner?
  const owner = Players:GetPlayerFromCharacter(model)

  if owner == nil then
    return nil
  end

  return if owner == Players.LocalPlayer then "local" else "other"
end

-- the Humanoid's, else the AnimationController's, made under it when it has
-- none, save on a player's character, whose Animator only its server makes
function animate.animatorOf(model: Model): Animator?
  const holder = model:FindFirstChildOfClass("Humanoid") or model:FindFirstChildOfClass("AnimationController")

  if holder == nil then
    return nil
  end

  const found = holder:FindFirstChildOfClass("Animator")

  if found or Players:GetPlayerFromCharacter(model) then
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

-- the track another client plays on its own character, as it replicates here
function animate.find(model: Model, id: number): AnimationTrack?
  const animator = animate.animatorOf(model)

  if animator == nil then
    return nil
  end

  const found = animator:GetTrackByAnimationId(`rbxassetid://{id}`)

  return if found and found.IsPlaying then found else nil
end

return animate
