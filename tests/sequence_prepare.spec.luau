const harness = require("@tests/harness")
const registry = require("@mod/registry")
const scheduler = require("@mod/scheduler")
const place = require("@mod/sequence/place")
const player = require("@mod/sequence/player")

const Promise = require("@pkg/Promise")

const describe, test, expect = harness.describe, harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

harness.liveGlobals()

const ORIGIN = CFrame.new(12, 3, -40) * CFrame.Angles(0, math.rad(35), 0)
const OFFSET = CFrame.new(1.5, -3, 2.25) * CFrame.Angles(0, math.rad(-20), 0)

const function row(parent: Instance?, class: string, name: string, attrs: { [string]: any }): Instance
  const inst = harness.make(class, parent)

  inst.Name = name

  for field, value in attrs do
    inst:SetAttribute(field, value)
  end

  return inst
end

-- what the host was handed to prepare: the copy as it stood then, since it is gone once prepared
type Prepared = { class: string, tags: { string }, below: { string }, lit: { string }, at: CFrame, frame: number }
type Seen = { prepared: { Prepared }, emitted: { CFrame } }

const function namesOf(list: { Instance }): { string }
  const names = {}

  for _, inst in list do
    table.insert(names, inst.Name)
  end

  table.sort(names)

  return names
end

-- the emitters among `list` still switched on
const function litOf(list: { Instance }): { Instance }
  const lit = {}

  for _, inst in list do
    if inst:IsA("ParticleEmitter") and (inst :: ParticleEmitter).Enabled then
      table.insert(lit, inst)
    end
  end

  return lit
end

-- a host that keeps what it is handed, and where each copy stood then
const function hostOf(seen: Seen, frame: () -> number): player.Host
  const function env()
    return { Finished = Promise.resolve(), Clear = function() end }
  end

  return {
    setup = true,
    emit = function(copy: Instance)
      table.insert(seen.emitted, (copy.Parent :: BasePart).CFrame)

      return env()
    end,
    prepare = function(copy: Instance)
      const holder = copy.Parent :: BasePart

      table.insert(seen.prepared, {
        class = copy.ClassName,
        tags = copy:GetTags(),
        below = namesOf(copy:GetDescendants()),
        lit = namesOf(litOf(copy:GetDescendants())),
        at = holder.CFrame,
        frame = frame(),
      })

      return env()
    end,
    enable = function() end,
    disable = function() end,
  }
end

-- an export of one world clip at frame 30, its effect an attachment holding
-- a spark, placed OFFSET from the World group's root. `inside`, the effect is
-- a folder holding that attachment beside a dust that prepares nothing
const function exported(inside: boolean?): Instance
  const root = row(nil, "Folder", "Export", {})
  const sequence = row(root, "Folder", "Seq", { version = 1, fps = 60, length = 90 })
  const world = row(sequence, "Folder", "World", { kind = "world", order = 1 })

  row(world, "Folder", "Crack", {
    kind = "clip",
    order = 1,
    frame = 30,
    tag = "VFXForgeItem_crack",
    attach = "world",
    offset = OFFSET,
  })

  const effects = row(root, "Folder", "Effects", {})
  const item = if inside then row(effects, "Folder", "Burst", {}) else nil
  const crack = row(item or effects, "Attachment", "Crack", {})

  crack:AddTag("Crack")

  const tagged = item or crack

  tagged:AddTag("VFXForgeItem_crack")

  const spark = row(crack, "ParticleEmitter", "Spark", {}) :: ParticleEmitter

  spark.Enabled = true

  if item then
    row(row(item, "Attachment", "Dust", {}), "ParticleEmitter", "Smoke", {})
  end

  return root
end

-- the harness's query reaches only what the harness made, and a play's copies are clones
const function query(root: Instance, selector: string): { Instance }
  if selector ~= "Attachment.Crack" then
    return harness.query(root, selector)
  end

  const found = {}

  for _, inst in root:GetDescendants() do
    if inst:IsA("Attachment") and inst:HasTag("Crack") then
      table.insert(found, inst)
    end
  end

  return found
end

const function register(prepares: boolean)
  registry.clear()
  registry.configure({ query = query })
  registry.register(
    {
      id = "crack",
      display = { name = "Crack" },
      classifier = "Attachment.Crack",
      attributes = {},
      properties = {},
      emit = function() end,
      prepare = if prepares then function() end else nil,
    } :: any,
    true
  )
end

-- the sequence played for `frames` frames, with the engine's Instance and a
-- workspace that holds instances stood in while it runs
const function played(root: Instance, frames: number): Seen
  const seen: Seen = { prepared = {}, emitted = {} }
  const constructor, world = Instance, workspace

  -- a stopped scheduler hands out no stamp, and one left stopped would leave
  -- every spec after this one without the stamps a started one gives
  const started = scheduler.stamp() ~= nil

  local count = 0

  -- selene: allow(unscoped_variables, incorrect_standard_library_use)
  Instance = harness.datatypes.Instance
  -- selene: allow(unscoped_variables, incorrect_standard_library_use)
  workspace = harness.make("Folder")

  const ok, err = pcall(function()
    const host = hostOf(seen, function()
      return count
    end)
    const handle = player.new(root, host):Play({ origin = ORIGIN })

    scheduler.start()

    for i = 1, frames do
      count = i
      harness.render(1 / 60)
    end

    scheduler.stop()
    handle:Clear()
  end)

  -- selene: allow(unscoped_variables, incorrect_standard_library_use)
  Instance = constructor
  -- selene: allow(unscoped_variables, incorrect_standard_library_use)
  workspace = world

  if started then
    scheduler.start()
  else
    scheduler.stop()
  end

  if not ok then
    error(err, 0)
  end

  return seen
end

harness.suite(function()
  describe("a sequence preparing its clips", function()
    test("a world clip is prepared at Play, on a copy standing where the clip's own is put", function()
      register(true)

      const seen = played(exported(), 40)

      expect(#seen.prepared).toBe(1)
      expect(seen.prepared[1].frame).toBe(0)
      expect(#seen.emitted).toBe(1)

      -- to the bit, since an effect looks its kept work up by where it stands
      expect(seen.prepared[1].at).toBe(seen.emitted[1])
      expect((seen.prepared[1].at.Position - (ORIGIN * OFFSET).Position).Magnitude < 1e-4).toBe(true)
    end)

    test("the prepared copy holds only what prepares", function()
      register(true)

      const copy = played(exported(true), 2).prepared[1]

      expect(copy.class).toBe("Folder")
      expect(#copy.tags).toBe(0)
      expect(table.concat(copy.below, " ")).toBe("Crack Spark")
      expect(#copy.lit).toBe(0)
    end)

    test("what the copy keeps is stilled where it stands, with its own attributes and tags", function()
      register(true)

      const model = harness.make("Model")
      const part = harness.make("Part", model) :: Part
      const crack = row(part, "Attachment", "Crack", { Radius = 12 }) :: Attachment
      const beside = harness.make("Part", model)

      part.Anchored = false
      part.CanCollide = true
      part.CanTouch = true
      part.CanQuery = true
      part.CFrame = ORIGIN
      crack.CFrame = OFFSET
      crack:AddTag("Crack")

      const switched = {}

      for _, class in { "ParticleEmitter", "PointLight", "Beam", "Trail", "Highlight" } do
        const inst = row(crack, class, class, {}) :: any

        inst.Enabled = true
        table.insert(switched, inst)
      end

      const sound = row(crack, "Sound", "Sound", {}) :: Sound

      sound.Playing = true
      sound.PlayOnRemove = true

      const stood, offset = part.CFrame, crack.CFrame

      place.bare(model)

      -- what holds the effect stays to place it, and nothing else does
      expect(beside.Parent).toBe(nil)
      expect(crack.Parent).toBe(part)
      expect(part.Parent).toBe(model)

      expect(part.Anchored).toBe(true)
      expect(part.CanCollide).toBe(false)
      expect(part.CanTouch).toBe(false)
      expect(part.CanQuery).toBe(false)
      expect((part :: any).LocalTransparencyModifier).toBe(1)

      for _, inst in switched do
        expect(`{inst.Name} {inst.Enabled}`).toBe(`{inst.Name} false`)
      end

      expect(sound.Playing).toBe(false)
      expect(sound.PlayOnRemove).toBe(false)

      -- to the bit: a prepare looks its work up by where the instance stands
      expect(part.CFrame).toBe(stood)
      expect(crack.CFrame).toBe(offset)
      expect(crack:GetAttribute("Radius")).toBe(12)
      expect(crack:HasTag("Crack")).toBe(true)
    end)

    test("a clip whose effect prepares nothing makes no copy", function()
      register(false)

      const seen = played(exported(), 40)

      expect(#seen.prepared).toBe(0)
      expect(#seen.emitted).toBe(1)
    end)

    test("a clip further off than the lookahead waits until it is near", function()
      register(true)

      const root = exported()
      const sequence = root:FindFirstChild("Seq") :: Instance
      const clip = (sequence:FindFirstChild("World") :: Instance):FindFirstChild("Crack") :: Instance

      sequence:SetAttribute("length", 600)
      clip:SetAttribute("frame", 300)

      const seen = played(root, 200)

      expect(#seen.prepared).toBe(1)
      expect(seen.prepared[1].frame > 150).toBe(true)
      expect(seen.prepared[1].frame <= 181).toBe(true)
      expect(#seen.emitted).toBe(0)
    end)
  end)
end)
