local value = require("@mod/value")
local frame = require("@mod/modifier_frame")
local codec = require("@mod/modifier_codec")
local color = require("@mod/color/color")
local mods = require("@mod/mods")
local harness = require("@tests/harness")
local effects = require("@srv/effects")
local utility = require("@mod/utility")
local registry = require("@mod/registry")
local emitters = require("@root/emitters")
local scheduler = require("@mod/scheduler")
local fake_pool = require("@tests/fake_pool")
local test, expect = harness.test, harness.expect

local mesh = require("@vfx/mesh")

const Color3 = harness.datatypes.Color3
const Vector3 = harness.datatypes.Vector3
const NumberRange = harness.datatypes.NumberRange

frame.configure(harness.fakeEncoding, harness.fakeCompression)

-- the mesh registered on the effects service and a fake pool, put back once
-- `body` ends
const function staged(body: (fake: fake_pool.Fake) -> ())
  const protect = utility.protectParent
  const constructor = Instance

  registry.clear()
  registry.configure({ query = harness.query })
  harness.reset()
  effects.init({ setup = true } :: any)
  registry.register(mesh)

  utility.protectParent = function() end

  -- selene: allow(unscoped_variables, incorrect_standard_library_use)
  Instance = harness.datatypes.Instance

  const fake = fake_pool.start({})
  const ok, err = pcall(body, fake)

  fake_pool.stop(fake)
  registry.clear()
  utility.protectParent = protect

  -- selene: allow(unscoped_variables, incorrect_standard_library_use)
  Instance = constructor

  if not ok then
    error(err, 0)
  end
end

-- a mesh model on the special mesh route, its Start and End each wearing a
-- decal named Face, the start's carrying `attributes`, living two seconds
const function model(attributes: { [string]: any }): (any, any)
  const m = harness.make("Model", harness.make("Folder")) :: any
  const start = harness.make("Part", m) :: any
  const goal = harness.make("Part", m) :: any

  start.Name, goal.Name = "Start", "End"
  start.Size, goal.Size = Vector3.new(4, 4, 4), Vector3.new(4, 4, 4)
  harness.make("SpecialMesh", start).MeshId = "rbxassetid://0"
  harness.make("SpecialMesh", goal).MeshId = "rbxassetid://0"

  const decal = harness.make("Decal", start) :: any
  const twin = harness.make("Decal", goal) :: any

  decal.Name, twin.Name = "Face", "Face"
  m:SetAttribute("EffectDuration", NumberRange.new(2, 2))

  for name, v in attributes do
    decal:SetAttribute(name, v)
  end

  return m, decal
end

const function tweened(obj: Instance, source: string, name: string, from: any, to: any)
  const queue = {
    { kind = "tween", chain = false, duration = 1, start = value.lit(from), finish = value.lit(to) },
  }

  obj:SetAttribute(mods.attrName(source, name), frame.frame(codec.encode({ v = 1, queue = queue })))
end

-- the decal the emit's one piece wears
const function worn(fake: fake_pool.Fake): any
  const pieces = fake.folder:GetChildren()

  expect(#pieces).toBe(1)

  return pieces[1]:FindFirstChildOfClass("Decal")
end

const function near(a: number, b: number)
  expect(math.abs(a - b) < 1e-5).toBe(true)
end

const function nearColor(a: Color3, b: Color3)
  near(a.R, b.R)
  near(a.G, b.G)
  near(a.B, b.B)
end

const function times(c: Color3, s: number): Color3
  return Color3.new(c.R * s, c.G * s, c.B * s)
end

const function glowGroup(): any
  for _, entry in mesh.layout do
    if type(entry) == "table" and entry.title == "Glow" then
      return entry
    end
  end

  return nil
end

harness.suite(function()
  harness.describe("a mesh's decal glow", function()
    test("Color mode multiplies the decal's color by its strength", function()
      staged(function(fake)
        const m = model({ GlowMode = "Color", GlowStrength = 3 })
        const env = effects.emit(0, m)

        nearColor(worn(fake).Color3, times(Color3.new(1, 1, 1), 3))

        env:Clear()
      end)
    end)

    test("Color mode composes a Color3 modifier with a strength tween", function()
      staged(function(fake)
        const from, to = Color3.new(1, 0, 0), Color3.new(0, 0, 1)
        const m, decal = model({ GlowMode = "Color", GlowStrength = 2 })

        tweened(decal, "property", "Color3", from, to)
        tweened(decal, "attribute", "GlowStrength", 2, 4)

        const env = effects.emit(0, m)
        const face = worn(fake)

        nearColor(face.Color3, times(from, 2))

        scheduler.frame(0.25)
        scheduler.frame(0.25)

        const mid = color.blend(from, to, 0.5)

        nearColor(face.Color3, times(mid, 3))

        scheduler.frame(0.5)
        scheduler.frame(0.25)

        nearColor(face.Color3, times(to, 4))

        env:Clear()
      end)
    end)

    test("Emissive mode writes EmissiveStrength and EmissiveTint from their tracks", function()
      staged(function(fake)
        const tint = Color3.new(1, 0.5, 0)
        const m, decal = model({ GlowMode = "Emissive", GlowStrength = 2, GlowTint = tint })

        tweened(decal, "attribute", "GlowStrength", 2, 4)

        const env = effects.emit(0, m)
        const face = worn(fake)

        near(face.EmissiveStrength, 2)
        nearColor(face.EmissiveTint, tint)
        nearColor(face.Color3, Color3.new(1, 1, 1))

        scheduler.frame(0.25)
        scheduler.frame(0.25)

        near(face.EmissiveStrength, 3)

        env:Clear()
      end)
    end)

    test("None leaves the decal's color and emissive alone", function()
      staged(function(fake)
        const cyan = Color3.new(0, 1, 1)
        const m, decal = model({ GlowStrength = 3, GlowTint = Color3.new(1, 0, 0) })

        decal.Color3 = cyan
        m.End.Face.Color3 = cyan

        const env = effects.emit(0, m)
        const face = worn(fake)

        scheduler.frame(0.5)

        nearColor(face.Color3, cyan)
        near(face.EmissiveStrength, 1)
        nearColor(face.EmissiveTint, Color3.new(1, 1, 1))

        env:Clear()
      end)
    end)

    for _, mode in { "None", "Emissive" } do
      test(`{mode} mode plays a Color3 modifier on the mesh's clock and holds its end`, function()
        staged(function(fake)
          const from, to = Color3.new(1, 0, 0), Color3.new(0, 0, 1)
          const m, decal = model({ GlowMode = mode })

          m:SetAttribute("DestroyDelay", 1)
          tweened(decal, "property", "Color3", from, to)

          const env = effects.emit(0, m)
          const face = worn(fake)

          nearColor(face.Color3, from)

          -- one frame behind would read a sixtieth of the blend short
          for k = 1, 150 do
            scheduler.frame(1 / 60)
            nearColor(face.Color3, color.blend(from, to, math.min(k / 60, 1)))
          end

          expect(emitters.claims(face)).toEqual({ Color3 = true })

          env:Clear()
        end)
      end)
    end

    test("a Color3 lane that holds one color still writes it under None", function()
      staged(function(fake)
        const blue = Color3.new(0, 0, 1)
        const m, decal = model({})

        tweened(decal, "property", "Color3", blue, blue)

        const env = effects.emit(0, m)
        const face = worn(fake)

        nearColor(face.Color3, blue)

        scheduler.frame(0.5)

        nearColor(face.Color3, blue)

        env:Clear()
      end)
    end)

    test("a mesh decal's animator on Color3 keeps the color from its mesh", function()
      staged(function(fake)
        const m, decal = model({})
        const animator = harness.make("RayValue", decal)

        animator:AddTag(utility.PROPERTY_ANIMATOR_TAG)
        animator:SetAttribute("Property", "Color3")
        tweened(decal, "property", "Color3", Color3.new(1, 0, 0), Color3.new(0, 0, 1))
        m.End.Face.Color3 = Color3.new(0, 1, 0)

        const env = effects.emit(0, m)
        const face = worn(fake)

        scheduler.frame(0.5)

        expect(emitters.claims(face)).toEqual({ Color3 = true })
        nearColor(face.Color3, Color3.new(1, 1, 1))

        env:Clear()
      end)
    end)

    -- an effect parented straight to the workspace has the place's whole tree
    -- beside it, and an enabled one dispatches every piece's decal each tick,
    -- so telling a mesh's decal apart asks no query: an emit asks above itself
    -- only to classify its own root, however many pieces it makes
    test("a mesh piece's decal is told apart with no query above the piece", function()
      staged(function(fake)
        const m = model({})
        local wide = 0

        m:SetAttribute("EmitCount", 6)

        for _ = 1, 50 do
          harness.make("Part", m.Parent)
        end

        registry.configure({
          query = function(root: Instance, selector: string)
            -- the name filter's check, once a name, reads the model's
            -- siblings and is no query above a piece
            const check = string.find(selector, '^> [%w_]+%[Name = ".*"%]$') ~= nil

            if not check and root ~= fake.folder and not root:IsDescendantOf(fake.folder) then
              wide += 1
            end

            return harness.query(root, selector)
          end,
        })

        for _ = 1, 3 do
          effects.emit(0, m):Clear()
        end

        expect(wide).toBe(3)

        const env = effects.emit(0, m)

        wide = 0

        for _, piece in fake.folder:GetChildren() do
          expect(emitters.claims(piece:FindFirstChildOfClass("Decal") :: Instance)).toEqual({ Color3 = true })
        end

        expect(wide).toBe(0)

        env:Clear()
      end)
    end)

    -- only a decal with a twin on End is the mesh's to color; another one on
    -- Start is the author's own, and its Color3 modifier plays on the piece
    test("a legacy piece's decal with no twin on End keeps its own Color3 modifier", function()
      staged(function(fake)
        const from, to = Color3.new(1, 0, 0), Color3.new(0, 0, 1)
        const m = model({})
        const own = harness.make("Decal", m:FindFirstChild("Start")) :: any

        own.Name = "Own"
        tweened(own, "property", "Color3", from, to)

        const env = effects.emit(0, m)
        const pieces = fake.folder:GetChildren()

        expect(#pieces).toBe(1)

        const worn = pieces[1]:FindFirstChild("Own") :: any

        expect(worn ~= nil).toBe(true)
        expect(emitters.claims(worn)).toBe(nil)

        scheduler.frame(0.25)
        scheduler.frame(0.25)

        expect(worn.Color3.B > 0).toBe(true)
        expect(worn.Color3.R < 1).toBe(true)

        env:Clear()
      end)
    end)

    test("a plain decal and a mesh model's own decal keep the applier", function()
      staged(function()
        const from, to = Color3.new(1, 0, 0), Color3.new(0, 0, 1)
        const part = harness.make("Part", harness.make("Folder"))
        const plain = harness.make("Decal", part) :: any
        const m, own = model({})

        part.Name = "Start"
        tweened(plain, "property", "Color3", from, to)

        expect(emitters.claims(plain)).toBe(nil)
        expect(emitters.claims(own)).toBe(nil)

        const env = effects.emit(0, part)

        scheduler.frame(0.25)
        scheduler.frame(0.25)

        expect(plain.Color3.B > 0).toBe(true)
        expect(m:FindFirstChild("Start") ~= nil).toBe(true)

        env:Clear()
      end)
    end)

    test("the mesh card's Glow group shows only where a SurfaceAppearance or a dressed frame can glow", function()
      const group = glowGroup()
      const plain = { TextureSet = "", FrameSet = "" }

      expect(group ~= nil).toBe(true)
      expect(type(group.hidden)).toBe("function")

      const dressed = model({})

      expect(group.hidden({ ref = dressed }, plain)).toBe(true)
      expect(group.hidden({ ref = dressed }, { TextureSet = "a", FrameSet = "" })).toBe(false)
      expect(group.hidden({ ref = dressed }, { TextureSet = "", FrameSet = "b" })).toBe(true)

      const frames = harness.make("Folder", dressed)

      frames.Name = "Frames"
      frames:SetAttribute("FrameSet", "b")

      for k = 1, 2 do
        harness.make("MeshPart", frames).Name = tostring(k)
      end

      expect(group.hidden({ ref = dressed }, { TextureSet = "", FrameSet = "b" })).toBe(true)

      harness.make("SurfaceAppearance", frames:FindFirstChild("2"))

      expect(group.hidden({ ref = dressed }, { TextureSet = "", FrameSet = "b" })).toBe(false)
      expect(group.hidden({ ref = dressed }, { TextureSet = "", FrameSet = "c" })).toBe(true)

      const surfaced = model({})

      harness.make("SurfaceAppearance", surfaced:FindFirstChild("Start"))

      expect(group.hidden({ ref = surfaced }, plain)).toBe(false)
    end)
  end)
end)
