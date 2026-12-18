local knob = require("@mod/knob")
local mods = require("@mod/mods")
local harness = require("@tests/harness")
local registry = require("@mod/registry")
local test, expect = harness.test, harness.expect
local Instance = harness.datatypes.Instance

local function noop() end

local function stub(id: string, extra: { [string]: any }?)
  local m = {
    id = id,
    display = { name = id, icon = id, order = 10 },
    classifier = "Beam",
    attributes = { EmitDelay = knob(0):min(0) },
    properties = {},
    emit = noop,
  }

  for k, v in extra or {} do
    m[k] = v
  end

  return m
end

harness.suite(function()
  harness.describe("registry.of and registry.scan", function()
    test("scan buckets every match by module and drops the components of a match", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(stub("beam"))
      registry.register(stub("owner", { classifier = "Model", components = "Beam" }))
      harness.reset()

      local root = Instance.new("Folder")
      local loose = harness.make("Beam", root)
      local model = harness.make("Model", root)
      local inner = harness.make("Beam", model)

      local hits = registry.scan(root)

      expect(#hits).toBe(2)

      local byInstance = {}

      for _, hit in hits do
        byInstance[hit.instance] = hit.effect.id
      end

      expect(byInstance[loose]).toBe("beam")
      expect(byInstance[model]).toBe("owner")
      expect(byInstance[inner]).toBe(nil)
    end)

    test("what a lightning's folders hold is the lightning's to play, and an emit above it plays none of it", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(stub("particle", { classifier = "ParticleEmitter" }))
      registry.register(
        stub("mesh", { classifier = "Model:has(> BasePart#Start):has(> BasePart#End)", components = "Instance" })
      )
      registry.register(stub("forge_lightning", {
        classifier = "Attachment.ForgeLightning",
        components = require("@vfx/forge_lightning").components,
      }))
      harness.reset()

      local part = harness.make("Part")
      local lightning = harness.make("Attachment", part)
      lightning:AddTag("ForgeLightning")

      local impact = harness.make("Folder", lightning)
      impact.Name = "EmitOnImpact"

      local ball = harness.make("Model", impact)
      harness.make("Part", ball).Name = "Start"
      harness.make("Part", ball).Name = "End"
      harness.make("ParticleEmitter", impact)

      local bolt = harness.make("Folder", lightning)
      bolt.Name = "Bolt"
      harness.make("ParticleEmitter", bolt)

      local loose = harness.make("ParticleEmitter", lightning)

      local above = registry.scan(part, registry.of(part))

      expect(#above).toBe(2)
      expect(above[1].instance).toBe(lightning)
      expect(above[2].instance).toBe(loose)

      local own = registry.scan(lightning, registry.of(lightning))

      expect(#own).toBe(1)
      expect(own[1].instance).toBe(loose)
    end)

    test("a hit that claims every descendant drops a hit any number of levels below it", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(stub("mesh", { classifier = "Model", components = "Instance" }))
      registry.register(stub("beam", { classifier = "Beam" }))
      harness.reset()

      local root = harness.make("Folder")
      local model = harness.make("Model", root)
      harness.make("Beam", harness.make("Part", harness.make("Folder", model)))
      local outside = harness.make("Beam", root)

      local hits = registry.scan(root)

      expect(#hits).toBe(2)

      local ids = {}

      for _, hit in hits do
        ids[hit.effect.id] = hit.instance
      end

      expect(ids.mesh == model).toBe(true)
      expect(ids.beam == outside).toBe(true)
    end)

    test("scan drops a hit that lies outside the root it was asked for", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(stub("debris", { classifier = "Attachment > Folder > Part" }))
      harness.reset()

      local part = harness.make("Part")
      local mine = harness.make("Attachment", part)
      local other = harness.make("Attachment", part)
      local piece = harness.make("Part", harness.make("Folder", mine))

      harness.make("Part", harness.make("Folder", other))

      local hits = registry.scan(mine)

      expect(#hits).toBe(1)
      expect(hits[1].instance).toBe(piece)
    end)

    test("scan hands back a legacy tween child with no effect, and a tagged one as its module's", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(stub("shake", { classifier = "RayValue.CameraShake" }))

      harness.reset()

      local root = harness.make("Folder")
      local part = harness.make("Part", root)
      local child = harness.make("RayValue", part)
      local shake = harness.make("RayValue", root)
      shake:AddTag("CameraShake")

      local hits = registry.scan(root)
      local byInstance = {}

      for _, hit in hits do
        byInstance[hit.instance] = hit
      end

      expect(#hits).toBe(2)
      expect(byInstance[shake].effect.id).toBe("shake")
      expect(byInstance[child].effect).toBe(nil)
      expect(byInstance[part]).toBe(nil)
    end)

    test("a legacy child under a subtree a module claims is that module's, not a hit", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(stub("mesh", { classifier = "Model", components = "Instance" }))

      harness.reset()

      local root = harness.make("Folder")
      local model = harness.make("Model", root)
      harness.make("RayValue", harness.make("Part", model))

      expect(#registry.scan(model, registry.get("mesh"))).toBe(0)
      expect(#registry.scan(root)).toBe(1)
    end)

    test("a legacy child naming a mod row of its parent's module is left to the row", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(stub("sound", { classifier = "Sound", properties = { Volume = knob():mod() } }))
      registry.register(stub("trail", { classifier = "Trail" }))

      harness.reset()

      local root = harness.make("Folder")
      local sound = harness.make("Sound", root)
      local trail = harness.make("Trail", root)

      harness.make("RayValue", sound).Name = "Volume"

      local tagged = harness.make("RayValue", sound)
      tagged.Name = "Volume"
      tagged:AddTag("AttributeTweener")

      local lifetime = harness.make("RayValue", trail)
      lifetime.Name = "Lifetime"

      local hits = registry.scan(root)
      local byInstance = {}

      for _, hit in hits do
        byInstance[hit.instance] = hit
      end

      -- a property row's queues lived on the attribute side too, so neither
      -- spelling of the sound's child is dispatched; the trail declares no
      -- rows at all, so its child still drives what it targets
      expect(#hits).toBe(3)
      expect(byInstance[sound].effect.id).toBe("sound")
      expect(byInstance[trail].effect.id).toBe("trail")
      expect(byInstance[lifetime].effect).toBe(nil)
    end)

    test("scan over every classifier shape finds each effect once and nothing else", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(stub("trail", { classifier = "Trail" }))
      registry.register(stub("particle", { classifier = "ParticleEmitter" }))
      registry.register(stub("sound", { classifier = "Sound" }))
      registry.register(stub("shake", { classifier = "RayValue.CameraShake" }))
      registry.register(stub("spin", { classifier = "Model:not(Model:has(> BasePart#Start):has(> BasePart#End))" }))
      registry.register(
        stub("mesh", { classifier = "Model:has(> BasePart#Start):has(> BasePart#End)", components = "Instance" })
      )
      registry.register(
        stub("screen", { classifier = "BasePart[$Enabled=true]:not(.Shockwave >> BasePart)", components = "Instance" })
      )
      registry.register(stub("origin", { classifier = "Attachment.Shockwave" }))
      registry.register(stub("ring", { classifier = ".Shockwave > #Rings > BasePart", components = "Instance" }))
      registry.register(stub("bolt", { classifier = "Attachment.LightningBolt", components = "Instance" }))

      harness.reset()

      local root = harness.make("Folder")
      harness.make("Trail", root)
      harness.make("ParticleEmitter", root)
      harness.make("Sound", root)
      harness.make("RayValue", root):AddTag("CameraShake")
      harness.make("RayValue", root)
      local spin = harness.make("Model", root)
      harness.make("Part", spin).Name = "Start"
      local mesh = harness.make("Model", root)
      harness.make("Part", mesh).Name = "Start"
      harness.make("Part", mesh).Name = "End"
      harness.make("ParticleEmitter", mesh)
      local screen = harness.make("Part", root)
      screen:SetAttribute("Enabled", true)
      harness.make("Sound", screen)
      local origin = harness.make("Attachment", root)
      origin:AddTag("Shockwave")
      local rings = harness.make("Folder", origin)
      rings.Name = "Rings"
      local piece = harness.make("Part", rings)
      piece:SetAttribute("Enabled", true)
      harness.make("Attachment", root):AddTag("LightningBolt")
      local plain = harness.make("Part", root)
      plain:SetAttribute(mods.attrName("attribute", "Transparency"), "x")

      local counts = {}

      for _, hit in registry.scan(root) do
        local id = if hit.effect ~= nil then hit.effect.id else "legacy"
        counts[id] = (counts[id] or 0) + 1
      end

      -- the untagged RayValue is the old format's tween child, and the part
      -- carrying nothing but a modifier attribute is still not a hit at all
      expect(counts).toEqual({
        trail = 1,
        particle = 1,
        sound = 1,
        shake = 1,
        spin = 1,
        mesh = 1,
        screen = 1,
        origin = 1,
        ring = 1,
        bolt = 1,
        legacy = 1,
      })
    end)
  end)
end)
