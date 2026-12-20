local harness = require("@tests/harness")
local effects = require("@srv/effects")
local lifetime = require("@mod/lifetime")
local registry = require("@mod/registry")
local scheduler = require("@mod/scheduler")
local fake_pool = require("@tests/fake_pool")
local test, expect = harness.test, harness.expect

local screen = require("@vfx/screen")
local play = require("@root/play/screen")

local CFrame = harness.datatypes.CFrame
local Vector2 = harness.datatypes.Vector2
local Vector3 = harness.datatypes.Vector3

const EPSILON = 1e-4
const DISTANCE = 1.5

local function near(a: any, b: any)
  return a:FuzzyEq(b, EPSILON)
end

-- where a screen part at the default distance and scale is held for `camera`
local function held(camera: any, depth: number): (Vector3, CFrame)
  const height = math.tan(math.rad(camera.FieldOfView / 2)) * DISTANCE * 2
  const width = camera.ViewportSize.X / camera.ViewportSize.Y * height

  return Vector3.new(width, height, depth), camera.CFrame * CFrame.new(0, 0, -DISTANCE)
end

-- a screen part kept outside the workspace, holding one child that lasts a
-- second and notes the part it plays under in `parents`, handed to `body` with
-- the pool it plays from and the camera, all put back once it ends
local function staged(body: (fake: fake_pool.Fake, template: Part, parents: { Instance }, camera: any) -> ())
  registry.clear()
  registry.configure({ query = harness.query })
  harness.reset()
  effects.init({ setup = true } :: any)

  const fake = fake_pool.start({})
  const engine = play.engine
  const camera = workspace.CurrentCamera :: any
  const before = camera.CFrame
  const parents = {}

  registry.register(screen)
  registry.register({
    id = "child",
    display = { name = "child", order = 10 },
    classifier = "Folder",
    attributes = {},
    properties = {},
    emit = function(ctx: any)
      table.insert(parents, ctx.ref.Parent)
      lifetime.wait(ctx.scope, 1)
    end,
  })

  play.engine = {
    drawn = function()
      return false
    end,
  }

  camera.FieldOfView = 70
  camera.ViewportSize = Vector2.new(1600, 900)
  camera.CFrame = CFrame.new(0, 10, 0) * CFrame.Angles(0, math.rad(30), 0)

  const storage = harness.make("Folder")
  const template = harness.make("Part", storage) :: Part

  template.CFrame = CFrame.new(186, 0, 0)
  template.Size = Vector3.new(1, 1, 0.2)
  template.CastShadow = true
  template.CanCollide = true
  template.CanTouch = true
  template.CanQuery = true
  template:SetAttribute("Enabled", true)

  -- only a Vector3 multiplies a Vector3 under this host, so the rows the
  -- placement multiplies with one are authored as one
  template:SetAttribute("PartScale", Vector3.one)
  template:SetAttribute("OffsetPosition", Vector3.zero)
  harness.make("Folder", template)

  const ok, err = pcall(body, fake, template, parents, camera)

  camera.CFrame = before
  camera.FieldOfView = nil
  camera.ViewportSize = nil
  play.engine = engine
  fake_pool.stop(fake)
  registry.clear()

  if not ok then
    error(err, 0)
  end
end

harness.suite(function()
  harness.describe("a screen part kept outside the workspace", function()
    test("plays what is under it on a copy placed in front of the camera every frame", function()
      staged(function(fake, template, parents, camera)
        const env = effects.emit(0, template)
        const copies = fake.folder:GetChildren()

        expect(#copies).toBe(1)

        const copy = copies[1] :: Part

        expect(#parents).toBe(1)
        expect(parents[1]).toBe(copy)

        expect(copy.CastShadow).toBe(false)
        expect(copy.CanCollide).toBe(false)
        expect(copy.CanTouch).toBe(false)
        expect(copy.CanQuery).toBe(false)

        local size, cframe = held(camera, 0.2)

        expect(near(copy.Size, size)).toBe(true)
        expect(near(copy.CFrame, cframe)).toBe(true)

        camera.CFrame = CFrame.new(5, 2, -3) * CFrame.Angles(math.rad(-10), math.rad(90), 0)
        scheduler.frame(1 / 60)

        size, cframe = held(camera, 0.2)

        expect(near(copy.Size, size)).toBe(true)
        expect(near(copy.CFrame, cframe)).toBe(true)
        expect(near(template.CFrame, CFrame.new(186, 0, 0))).toBe(true)
        expect(near(template.Size, Vector3.new(1, 1, 0.2))).toBe(true)

        env:Clear()

        expect(#fake.folder:GetChildren()).toBe(0)
      end)
    end)

    test("lets its copy go once what is under it has played out", function()
      staged(function(fake, template)
        effects.emit(0, template)

        expect(#fake.folder:GetChildren()).toBe(1)

        scheduler.frame(0.6)

        expect(#fake.folder:GetChildren()).toBe(1)

        scheduler.frame(0.6)

        expect(#fake.folder:GetChildren()).toBe(0)
      end)
    end)
  end)
end)
