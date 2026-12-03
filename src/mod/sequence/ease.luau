local ease = {}

local PI = math.pi
local BACK = 1.70158
local BACK_IN_OUT = BACK * 1.525
local ELASTIC = 0.3
local ELASTIC_IN_OUT = 0.45

const function bounceOut(alpha: number): number
  if alpha < 1 / 2.75 then
    return 7.5625 * alpha * alpha
  end

  if alpha < 2 / 2.75 then
    const shifted = alpha - 1.5 / 2.75

    return 7.5625 * shifted * shifted + 0.75
  end

  if alpha < 2.5 / 2.75 then
    const shifted = alpha - 2.25 / 2.75

    return 7.5625 * shifted * shifted + 0.9375
  end

  const shifted = alpha - 2.625 / 2.75

  return 7.5625 * shifted * shifted + 0.984375
end

const function elasticIn(alpha: number, period: number): number
  if alpha <= 0 then
    return 0
  end

  if alpha >= 1 then
    return 1
  end

  return -(2 ^ (10 * (alpha - 1))) * math.sin((alpha - 1 - period / 4) * 2 * PI / period)
end

const function elasticOut(alpha: number, period: number): number
  if alpha <= 0 then
    return 0
  end

  if alpha >= 1 then
    return 1
  end

  return 2 ^ (-10 * alpha) * math.sin((alpha - period / 4) * 2 * PI / period) + 1
end

-- each style's In curve; Out and InOut are built from it where the style is symmetric
const function powerIn(power: number): (number) -> number
  return function(alpha: number)
    return alpha ^ power
  end
end

const IN = {
  Linear = function(alpha: number)
    return alpha
  end,
  Sine = function(alpha: number)
    return 1 - math.cos(alpha * PI / 2)
  end,
  Quad = powerIn(2),
  Cubic = powerIn(3),
  Quart = powerIn(4),
  Quint = powerIn(5),
  Exponential = function(alpha: number)
    if alpha <= 0 then
      return 0
    end

    return 2 ^ (10 * alpha - 10)
  end,
  Circular = function(alpha: number)
    return 1 - math.sqrt(1 - alpha * alpha)
  end,
  Back = function(alpha: number)
    return (BACK + 1) * alpha ^ 3 - BACK * alpha * alpha
  end,
  Bounce = function(alpha: number)
    return 1 - bounceOut(1 - alpha)
  end,
  Elastic = function(alpha: number)
    return elasticIn(alpha, ELASTIC)
  end,
}

const function out(style: string, alpha: number): number
  if style == "Elastic" then
    return elasticOut(alpha, ELASTIC)
  end

  if style == "Bounce" then
    return bounceOut(alpha)
  end

  return 1 - IN[style](1 - alpha)
end

const function inOut(style: string, alpha: number): number
  if style == "Back" then
    const overshoot = BACK_IN_OUT

    if alpha < 0.5 then
      const doubled = 2 * alpha

      return doubled * doubled * ((overshoot + 1) * doubled - overshoot) / 2
    end

    const doubled = 2 * alpha - 2

    return (doubled * doubled * ((overshoot + 1) * doubled + overshoot) + 2) / 2
  end

  if style == "Elastic" then
    if alpha <= 0 then
      return 0
    end

    if alpha >= 1 then
      return 1
    end

    const turn = (2 * alpha - 1 - ELASTIC_IN_OUT / 4) * 2 * PI / ELASTIC_IN_OUT

    if alpha < 0.5 then
      return -0.5 * 2 ^ (20 * alpha - 10) * math.sin(turn)
    end

    return 0.5 * 2 ^ (-20 * alpha + 10) * math.sin(turn) + 1
  end

  if alpha < 0.5 then
    return IN[style](2 * alpha) / 2
  end

  return 1 - IN[style](2 - 2 * alpha) / 2
end

function ease.value(style: string, direction: string, alpha: number): number
  if style == "Constant" then
    return if alpha >= 1 then 1 else 0
  end

  if not IN[style] then
    return alpha
  end

  if direction == "In" then
    return IN[style](alpha)
  end

  if direction == "Out" then
    return out(style, alpha)
  end

  return inOut(style, alpha)
end

return ease
