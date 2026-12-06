-- the age a steered copy is run to on its reveal, too short to move it
-- visibly. measured 2026-12-06: Loop at a framerate of aim / AGE lands on the
-- aimed cell exactly, late cells included
const AGE = 1e-4

const common = {}

common.AGE = AGE

-- the cells a flipbook layout holds, 1 for none. a Custom one is a grid of
-- `sizeX` by `sizeY` cells
function common.count(layout: EnumItem, sizeX: number?, sizeY: number?): number
  if layout == Enum.ParticleFlipbookLayout.Custom then
    return math.max((sizeX or 1) * (sizeY or 1), 1)
  elseif layout == Enum.ParticleFlipbookLayout.Grid2x2 then
    return 4
  elseif layout == Enum.ParticleFlipbookLayout.Grid4x4 then
    return 16
  elseif layout == Enum.ParticleFlipbookLayout.Grid8x8 then
    return 64
  end

  return 1
end

-- the flipbook's phase for a particle `age` seconds into a `life`, its cell
-- being the floor. `start` is the cell a Loop with StartRandom starts on, or
-- the one a Random particle keeps, else 0. a PingPong does not repeat its
-- ends (measured), and on its way back keeps its cell as the floor
function common.phase(
  mode: EnumItem,
  age: number,
  life: number,
  framerate: number,
  cells: number,
  start: number
): number
  if cells <= 1 then
    return 0
  end

  if mode == Enum.ParticleFlipbookMode.OneShot then
    const share = if life > 0 then age / life else 1

    return math.clamp(share * cells, 0, cells - 1)
  elseif mode == Enum.ParticleFlipbookMode.Random then
    return start + 0.5
  elseif mode == Enum.ParticleFlipbookMode.PingPong then
    const run = math.max(age * framerate, 0)
    const whole = math.floor(run)
    const k = whole % (2 * cells - 2)
    const fraction = run - whole

    if k < cells then
      return k + fraction
    end

    return (2 * cells - 2 - k) + math.min(1 - fraction, 0.999)
  end

  return (math.max(age * framerate, 0) + start) % cells
end

-- where a copy aims inside its cell: the middle, or the true phase when the
-- flipbook blends its frames, since the crossfade follows it
function common.aim(phase: number, blend: boolean): number
  if blend then
    return phase
  end

  return math.floor(phase) + 0.5
end

-- the framerate that puts a copy run to AGE at `aim`
function common.framerate(aim: number): number
  return aim / AGE
end

return common
