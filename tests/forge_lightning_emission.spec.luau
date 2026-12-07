-- the harness installs CFrame, Vector3, Enum and Random as globals, so it is required before the modules under test
const harness = require("@tests/harness")
const path = require("@mod/lightning/path")
const emission = require("@mod/lightning/emission")
const path_curve = require("@mod/common/path_curve")
const describe, test, expect = harness.describe, harness.test, harness.expect

const CFrame = harness.datatypes.CFrame
const Vector3 = harness.datatypes.Vector3

const DRAWS = 300
const EPSILON = 1e-4
const SIZE = Vector3.new(4, 6, 10)
const HALF = SIZE / 2
const REF = CFrame.new(3, -2, 7) * CFrame.fromOrientation(0.4, 1.1, -0.3)
const SHAPES = { "Box", "Cylinder", "Disc", "Sphere" }

-- the lightning's attachment as it sits in its part, turned and off center, and the part's frame in its space
const ATTACHED = CFrame.new(1.2, -2.5, 3) * CFrame.fromOrientation(0.7, -0.4, 1.9)
const HOST = ATTACHED:Inverse()

-- lune's CFrame.lookAt faces away from its target where Studio's faces it, and a shape's frame is built on it, so
-- which way out is is read off the host
const SENSE = CFrame.lookAt(Vector3.zero, Vector3.xAxis).LookVector.X

-- a 20 stud bolt straight down in the lightning's space, bulging out along +X
const ARC = (
  path_curve.fromPlain({
    { position = { 0, 0, 0 }, right = { 6, -6, 0 } },
    { position = { 0, -20, 0 }, left = { 6, 6, 0 } },
  })
) :: path_curve.Curve

const function rowsOf(overrides: { [string]: any }): { [string]: any }
  const attrs = {
    Shape = "Box",
    ShapeStyle = "Volume",
    ShapeFace = "Outward",
    ShapePartial = 1,
    EmissionDirection = "Top",
    Target = "End",
  }

  for name, value in overrides do
    attrs[name] = value
  end

  return attrs
end

const function emissionOf(overrides: { [string]: any }, seed: number?): emission.Emission
  return emission.of(rowsOf(overrides), Random.new(seed or 11)) :: emission.Emission
end

-- where a strike starts, in the ref's space, under any Target
const function startOf(placed: emission.Placement): any
  if placed.lift then
    return placed.lift.Position
  end

  return placed.nudge
end

-- a Vector3 under both hosts, or a vector, which lune keeps apart from it
const function near(a: any, b: any, epsilon: number?): boolean
  const gap = a - b
  const length = if type(gap) == "vector" then vector.magnitude(gap) else gap.Magnitude

  return length < (epsilon or EPSILON)
end

const function toVector(v: any): vector
  return vector.create(v.X, v.Y, v.Z)
end

-- each start's position scaled into the unit shape, and how far it sits out along its axis
const function inside(name: string, p: any, surface: boolean): boolean
  const s = Vector3.new(p.X / HALF.X, p.Y / HALF.Y, p.Z / HALF.Z)

  if name == "Box" then
    const within = math.abs(s.X) <= 1 + EPSILON and math.abs(s.Y) <= 1 + EPSILON and math.abs(s.Z) <= 1 + EPSILON

    return within and (not surface or math.abs(s.Y - 1) < EPSILON)
  end

  if name == "Sphere" then
    const radius = s.Magnitude

    return radius <= 1 + EPSILON and (not surface or math.abs(radius - 1) < EPSILON)
  end

  -- a cylinder on Top runs along X, as a Cylinder part does, its surface the curved side
  if name == "Cylinder" then
    const radius = math.sqrt(s.Y * s.Y + s.Z * s.Z)
    const within = radius <= 1 + EPSILON and math.abs(s.X) <= 1 + EPSILON

    return within and (not surface or math.abs(radius - 1) < EPSILON)
  end

  -- a disc on Top lies across Y, its surface the top face
  const radius = math.sqrt(s.X * s.X + s.Z * s.Z)
  const within = radius <= 1 + EPSILON and math.abs(s.Y) <= 1 + EPSILON

  return within and (not surface or math.abs(s.Y - 1) < EPSILON)
end

harness.suite(function()
  describe("lightning emission", function()
    test("None is no shape, and frames and shifts as the bolt always did", function()
      const offset = Vector3.new(1, -2, 0.5)

      expect(emission.shaped(rowsOf({ Shape = "None" }))).toBe(false)
      expect(emission.of(rowsOf({ Shape = "None" }), Random.new(1))).toBe(nil)
      expect(emission.frame(REF, nil, Vector3.zero) == REF).toBe(true)
      expect(emission.frame(REF, nil, offset) == REF * CFrame.new(offset)).toBe(true)
      expect(emission.shift(offset, nil) == offset).toBe(true)

      for _, name in SHAPES do
        expect(emission.shaped(rowsOf({ Shape = name }))).toBe(true)
      end
    end)

    test("every start lies in the shape for Volume and on it for Surface, under every Target", function()
      for _, name in SHAPES do
        for _, style in { "Volume", "Surface" } do
          for _, target in { "End", "Ground", "Direction" } do
            const shape = emissionOf({ Shape = name, ShapeStyle = style, Target = target })

            for _ = 1, DRAWS do
              const placed = emission.place(shape, CFrame.identity, SIZE)

              expect((placed.lift ~= nil) == (target == "Direction")).toBe(true)
              expect(inside(name, startOf(placed), style == "Surface")).toBe(true)
            end
          end
        end
      end
    end)

    test("a host of no size starts every bolt at the ref, facing Direction's side", function()
      const shape = emissionOf({ Shape = "Sphere", Target = "Direction", EmissionDirection = "Right" })
      const placed = emission.place(shape, HOST, Vector3.zero)
      const lift = placed.lift :: any

      expect(near(lift.Position, Vector3.zero)).toBe(true)
      expect(near(lift.UpVector, Vector3.xAxis * SENSE)).toBe(true)
    end)

    test("None takes nothing from the emit's generator, and a shape one seed", function()
      const random = Random.new(5)
      const twin = Random.new(5)

      expect(emission.seed(rowsOf({ Shape = "None" }), random)).toBe(nil)
      expect(random:NextInteger(1, 1000) == twin:NextInteger(1, 1000)).toBe(true)
      expect(emission.seed(rowsOf({ Shape = "Disc" }), random)).toBe(twin:NextInteger(1, 2 ^ 31 - 2))
      expect(random:NextInteger(1, 1000) == twin:NextInteger(1, 1000)).toBe(true)
    end)

    test("a turned attachment off the part's center keeps every start in the part, facing the part's sides", function()
      for _, name in SHAPES do
        for _, style in { "Volume", "Surface" } do
          for _, target in { "End", "Direction" } do
            const shape = emissionOf({ Shape = name, ShapeStyle = style, Target = target })

            for _ = 1, DRAWS do
              const placed = emission.place(shape, HOST, SIZE)
              const inPart = ATTACHED:PointToWorldSpace(startOf(placed))

              expect(inside(name, inPart, style == "Surface")).toBe(true)

              -- a box's surface start shoots out of the part's top, whatever way the attachment is turned
              if name == "Box" and style == "Surface" and target == "Direction" then
                const up = ATTACHED:VectorToWorldSpace((placed.lift :: any).UpVector)

                expect(near(up, Vector3.yAxis * SENSE)).toBe(true)
              end
            end
          end
        end
      end
    end)

    test("a restrike draws a new start, a reshape keeps it, and a skipped strike still takes its draw", function()
      const asked = { count = 0 }

      const function host()
        asked.count += 1

        return CFrame.identity, SIZE
      end

      const rows = { Shape = "Sphere", ShapeFace = "InAndOut", Target = "Direction" }
      const steady = emission.starts(emissionOf(rows, 7))
      const hitched = emission.starts(emissionOf(rows, 7))

      const first = emission.at(steady, 1, host) :: emission.Placement

      -- Jitter and Flow reshape within a strike, asking for the strike they are in
      for _ = 1, 5 do
        expect(emission.at(steady, 1, host)).toBe(first)
      end

      expect(asked.count).toBe(1)

      const second = emission.at(steady, 2, host) :: emission.Placement
      const third = emission.at(steady, 3, host) :: emission.Placement

      expect(startOf(second) ~= startOf(first)).toBe(true)
      expect(startOf(third) ~= startOf(second)).toBe(true)

      -- a hitch past strike 2 lands strike 3 where the steady bolt's third start is
      emission.at(hitched, 1, host)

      const skipped = emission.at(hitched, 3, host) :: emission.Placement

      expect(startOf(skipped) == startOf(third)).toBe(true)
      expect(skipped.lift == third.lift).toBe(true)
    end)

    test("a bolt shooting down the ref's up axis turns half way round, unrolled", function()
      const shape = emissionOf({
        Shape = "Box",
        ShapeStyle = "Surface",
        EmissionDirection = "Bottom",
        Target = "Direction",
        ShapeFace = if SENSE > 0 then "Outward" else "Inward",
      })
      const lift = emission.place(shape, CFrame.identity, SIZE).lift :: any

      expect(math.abs(lift.Position.Y + HALF.Y) < EPSILON).toBe(true)
      expect(near(lift.UpVector, -Vector3.yAxis)).toBe(true)
      expect(near(lift.RightVector, Vector3.xAxis)).toBe(true)
      expect(near(lift.LookVector, Vector3.zAxis)).toBe(true)
    end)

    test("a cylinder's bolts shoot out of its curved side and a disc's out of its face", function()
      const cylinder =
        emissionOf({ Shape = "Cylinder", ShapeStyle = "Surface", ShapeFace = "Outward", Target = "Direction" })
      const disc = emissionOf({ Shape = "Disc", ShapeStyle = "Surface", ShapeFace = "Outward", Target = "Direction" })

      for _ = 1, DRAWS do
        const side = emission.place(cylinder, CFrame.identity, SIZE).lift :: any
        const p = side.Position
        const radial = Vector3.new(0, p.Y, p.Z)

        expect(near(side.UpVector, radial.Unit * SENSE)).toBe(true)

        const face = emission.place(disc, CFrame.identity, SIZE).lift :: any

        expect(near(face.UpVector, Vector3.yAxis * SENSE)).toBe(true)
      end
    end)

    test("End and Ground move the start alone, as StartOffset does", function()
      const shape = emissionOf({ Shape = "Sphere", Target = "Ground" })
      const placed = emission.place(shape, CFrame.identity, SIZE)
      const offset = Vector3.new(0, 1, 0)
      const shift = emission.shift(offset, placed)

      expect(near(shift, offset + (placed.nudge :: any))).toBe(true)
      expect(emission.frame(REF, placed, shift) == REF * CFrame.new(shift)).toBe(true)
    end)

    test("Outward shoots each bolt along the shape's outward normal and Inward against it", function()
      for _, face in { "Outward", "Inward" } do
        const shape = emissionOf({ Shape = "Sphere", ShapeStyle = "Surface", ShapeFace = face, Target = "Direction" })
        const sign = if face == "Outward" then SENSE else -SENSE

        for _ = 1, DRAWS do
          const lift = emission.place(shape, CFrame.identity, Vector3.new(8, 8, 8)).lift :: any

          expect(near(lift.UpVector, lift.Position.Unit * sign)).toBe(true)
        end
      end
    end)

    test("InAndOut shoots each bolt out or in, both over many strikes", function()
      const shape =
        emissionOf({ Shape = "Sphere", ShapeStyle = "Surface", ShapeFace = "InAndOut", Target = "Direction" })
      local outward, inward = 0, 0

      for _ = 1, DRAWS do
        const lift = emission.place(shape, CFrame.identity, Vector3.new(8, 8, 8)).lift :: any
        const along = lift.UpVector:Dot(lift.Position.Unit) * SENSE

        if along > 1 - EPSILON then
          outward += 1
        elseif along < -1 + EPSILON then
          inward += 1
        end
      end

      expect(outward + inward).toBe(DRAWS)
      expect(outward > DRAWS / 4 and inward > DRAWS / 4).toBe(true)
    end)

    test("a bolt facing the ref's up axis keeps the ref's frame unrolled", function()
      const shape =
        emissionOf({ Shape = "Box", Target = "Direction", ShapeFace = if SENSE > 0 then "Outward" else "Inward" })
      const lift = emission.place(shape, CFrame.identity, SIZE).lift :: any

      expect(near(lift.RightVector, Vector3.xAxis)).toBe(true)
      expect(near(lift.UpVector, Vector3.yAxis)).toBe(true)
      expect(near(lift.LookVector, -Vector3.zAxis)).toBe(true)
    end)

    test("one seed draws the same starts strike after strike, another seed others", function()
      for _, target in { "End", "Direction" } do
        const rows = { Shape = "Sphere", ShapeFace = "InAndOut", Target = target }
        const a = emissionOf(rows, 42)
        const b = emissionOf(rows, 42)
        const c = emissionOf(rows, 43)
        local differs = false

        for _ = 1, 20 do
          const one = emission.place(a, CFrame.identity, SIZE)
          const two = emission.place(b, CFrame.identity, SIZE)
          const other = emission.place(c, CFrame.identity, SIZE)

          expect(startOf(one) == startOf(two)).toBe(true)
          expect(one.lift == two.lift).toBe(true)

          if startOf(one) ~= startOf(other) then
            differs = true
          end
        end

        expect(differs).toBe(true)
      end
    end)

    test("a drawn Path runs from each bolt's own start, and under Direction turns with the bolt", function()
      const shape = emissionOf({ Shape = "Sphere", ShapeStyle = "Surface", Target = "Direction" })
      -- mostly along the drawn chord, clear of the half turn a bolt run back along it takes
      const aim = Vector3.new(6, -15, 4)
      const bare = path.bend(ARC) :: path.Bend
      const bent = path.bend(ARC) :: path.Bend

      -- the bolt with no shape, from the ref
      path.place(
        bare,
        toVector(REF.Position),
        toVector(REF:PointToWorldSpace(aim)),
        toVector(REF.XVector),
        toVector(REF.YVector),
        toVector(REF.ZVector)
      )

      for _ = 1, 20 do
        const placed = emission.place(shape, CFrame.identity, SIZE)
        const now = emission.frame(REF, placed, Vector3.zero)
        const finish = now:PointToWorldSpace(aim)

        path.place(
          bent,
          toVector(now.Position),
          toVector(finish),
          toVector(now.XVector),
          toVector(now.YVector),
          toVector(now.ZVector)
        )

        expect(near(path.along(bent, 0), toVector(now.Position))).toBe(true)
        expect(near(path.along(bent, 1), toVector(finish), 1e-3)).toBe(true)

        -- the same curve the bare bolt lays, carried from the ref onto the bolt's own frame
        const carry = now * REF:Inverse()

        for i = 1, 8 do
          const share = i / 8
          const drawn = path.along(bare, share)
          const want = carry:PointToWorldSpace(Vector3.new(drawn.x, drawn.y, drawn.z))

          expect(near(path.along(bent, share), toVector(want), 1e-3)).toBe(true)
        end
      end
    end)

    test("a drawn Path on End runs from the shaped start to the same end", function()
      const shape = emissionOf({ Shape = "Box", Target = "End" })
      const bend = path.bend(ARC) :: path.Bend
      const finish = REF:PointToWorldSpace(Vector3.new(0, -20, 0))

      for _ = 1, 20 do
        const placed = emission.place(shape, CFrame.identity, SIZE)
        const now = emission.frame(REF, placed, emission.shift(Vector3.zero, placed))

        expect(near(now.Position, REF:PointToWorldSpace(placed.nudge :: any))).toBe(true)

        path.place(
          bend,
          toVector(now.Position),
          toVector(finish),
          toVector(now.XVector),
          toVector(now.YVector),
          toVector(now.ZVector)
        )

        expect(near(path.along(bend, 0), toVector(now.Position))).toBe(true)
        expect(near(path.along(bend, 1), toVector(finish), 1e-3)).toBe(true)
      end
    end)
  end)
end)
