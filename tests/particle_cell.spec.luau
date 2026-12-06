local cell = require("@mod/common/particle_cell")
local harness = require("@tests/harness")

local test, expect = harness.test, harness.expect

local Mode = Enum.ParticleFlipbookMode

-- the cell a particle draws at an age
local function at(mode: EnumItem, age: number, cells: number, rate: number, start: number?, life: number?): number
  return math.floor(cell.phase(mode, age, life or 1, rate, cells, start or 0))
end

harness.suite(function()
  test("particle cell lands where the engine draws it", function()
    expect(at(Mode.Loop, 15.5, 16, 1)).toBe(15)
    expect(at(Mode.Loop, 16.5, 16, 1)).toBe(0)
    expect(at(Mode.Loop, 20.5, 16, 1)).toBe(4)
    expect(at(Mode.Loop, 70.5, 16, 1)).toBe(6)
    expect(at(Mode.Loop, 0.25, 16, 10, 3)).toBe(5)

    local sixteen = { 0, 15, 14, 1, 0 }

    for i, age in { 0.5, 15.5, 16.5, 29.5, 30.5 } do
      expect(at(Mode.PingPong, age, 16, 1)).toBe(sixteen[i])
    end

    local four = { 0, 1, 2, 3, 2, 1, 0, 1 }

    for i, cellIndex in four do
      expect(at(Mode.PingPong, i - 0.5, 4, 1)).toBe(cellIndex)
    end

    expect(at(Mode.OneShot, 0.3, 16, 1)).toBe(4)
    expect(at(Mode.OneShot, 0.9999999, 16, 1)).toBe(15)
    expect(at(Mode.OneShot, 1, 16, 1)).toBe(15)

    expect(at(Mode.Random, 0, 16, 1, 7)).toBe(7)
    expect(at(Mode.Random, 123.4, 16, 1, 7)).toBe(7)
  end)

  test("particle cell counts, aims and steers", function()
    local Layout = Enum.ParticleFlipbookLayout

    expect(cell.count(Layout.Grid2x2)).toBe(4)
    expect(cell.count(Layout.Grid4x4)).toBe(16)
    expect(cell.count(Layout.Grid8x8)).toBe(64)
    expect(cell.count(Layout.None)).toBe(1)

    expect(cell.aim(4.8, false)).toBe(4.5)
    expect(cell.aim(4.8, true)).toBe(4.8)
    expect(cell.framerate(4.5)).toBe(45000)
  end)
end)
