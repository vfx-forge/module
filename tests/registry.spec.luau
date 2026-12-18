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
    test("of classifies an instance whatever its name spells", function()
      registry.clear()
      registry.configure({ query = harness.query })
      registry.register(stub("spin", { classifier = "Model:not(Model:has(> BasePart#Start):has(> BasePart#End))" }))
      registry.register(stub("mesh", { classifier = "Model:has(> BasePart#Start):has(> BasePart#End)" }))
      harness.reset()

      local workspace = harness.make("Workspace", harness.make("DataModel"))

      for _, name in { "Fire Effect-2", 'a "big" one', "a, b > c", "x]y", "back\\slash", "" } do
        local rig = harness.make("Model", workspace)
        local plain = harness.make("Model", workspace)

        rig.Name, plain.Name = name, name
        harness.make("Part", rig).Name = "Start"
        harness.make("Part", rig).Name = "End"

        expect(registry.of(rig).id).toBe("mesh")
        expect(registry.of(plain).id).toBe("spin")
      end
    end)

    -- a name the engine might read back otherwise in quotes, trimmed or with
    -- its punctuation taken for selector syntax, is asked with no name filter,
    -- which the leading `>` alone keeps to the root's children
    test("of asks a name with edge spaces or selector punctuation with no name filter", function()
      registry.clear()

      local filtered: { string } = {}

      registry.configure({
        query = function(root: Instance, selector: string)
          if string.find(selector, "Name =", 1, true) then
            table.insert(filtered, selector)
          end

          return harness.query(root, selector)
        end,
      })
      registry.register(stub("spin", { classifier = "Model:not(Model:has(> BasePart#Start):has(> BasePart#End))" }))
      registry.register(stub("mesh", { classifier = "Model:has(> BasePart#Start):has(> BasePart#End)" }))
      harness.reset()

      local workspace = harness.make("Workspace", harness.make("DataModel"))
      local names = { " lead", "trail ", "   ", "it's", "a>b", "f(x)", "a:b", "$x", "#x", "a.b", "a=b", "" }
      local got, want = {}, {}

      for _, name in names do
        local rig = harness.make("Model", workspace)
        local plain = harness.make("Model", workspace)

        rig.Name, plain.Name = name, name
        harness.make("Part", rig).Name = "Start"
        harness.make("Part", rig).Name = "End"

        local rigId = registry.of(rig)
        local plainId = registry.of(plain)

        table.insert(got, `[{name}] {rigId and rigId.id} {plainId and plainId.id}`)
        table.insert(want, `[{name}] mesh spin`)
      end

      expect(table.concat(got, "\n")).toBe(table.concat(want, "\n"))
      expect(table.concat(filtered, "\n")).toBe("")
    end)

    -- the filter is checked against the engine once a name: an engine that
    -- read a quoted name as something else would find nothing by it, and the
    -- instance would go unclassified
    test("of leaves the name filter off for a name the engine does not find by it", function()
      registry.clear()

      local checks = 0

      registry.configure({
        query = function(root: Instance, selector: string)
          if string.find(selector, "Name =", 1, true) then
            if string.find(selector, "^> Model%[") then
              checks += 1
            end

            return {}
          end

          return harness.query(root, selector)
        end,
      })
      registry.register(stub("spin", { classifier = "Model:not(Model:has(> BasePart#Start):has(> BasePart#End))" }))
      registry.register(stub("mesh", { classifier = "Model:has(> BasePart#Start):has(> BasePart#End)" }))
      harness.reset()

      local workspace = harness.make("Workspace", harness.make("DataModel"))
      local rig = harness.make("Model", workspace)
      local plain = harness.make("Model", workspace)

      rig.Name, plain.Name = "Fire", "Fire"
      harness.make("Part", rig).Name = "Start"
      harness.make("Part", rig).Name = "End"

      for _ = 1, 3 do
        expect(registry.of(rig).id).toBe("mesh")
        expect(registry.of(plain).id).toBe("spin")
      end

      expect(checks).toBe(1)
    end)

    test("of asks the classifier as written when the engine refuses its anchored spelling", function()
      registry.clear()

      local refusals = 0

      registry.configure({
        query = function(root: Instance, selector: string)
          if string.find(selector, "^%s*>") and not string.find(selector, '^> [%w_]+%[Name = ".*"%]$') then
            refusals += 1
            error("unsupported selector")
          end

          return harness.query(root, selector)
        end,
      })
      registry.register(stub("spin", { classifier = "Model:not(Model:has(> BasePart#Start):has(> BasePart#End))" }))
      registry.register(stub("mesh", { classifier = "Model:has(> BasePart#Start):has(> BasePart#End)" }))
      harness.reset()

      local workspace = harness.make("Workspace", harness.make("DataModel"))
      local rig = harness.make("Model", workspace)
      local plain = harness.make("Model", workspace)

      rig.Name, plain.Name = "Fire", "Fire"
      harness.make("Part", rig).Name = "Start"
      harness.make("Part", rig).Name = "End"

      for _ = 1, 3 do
        expect(registry.of(rig).id).toBe("mesh")
        expect(registry.of(plain).id).toBe("spin")
      end

      -- the name's filtered spelling once, then the anchored one once for
      -- each module's classifier, never again
      expect(refusals).toBe(3)
    end)

    -- an engine that refused one name's filtered spelling has said nothing
    -- about the classifier: that name is asked anchored alone, and every
    -- other name stays anchored and filtered, never asked of the whole tree
    test("a refusal of one name's filtered spelling leaves the classifier anchored", function()
      registry.clear()

      local refusals, filtered, plain = 0, 0, 0

      registry.configure({
        query = function(root: Instance, selector: string)
          const check = string.find(selector, '^> [%w_]+%[Name = ".*"%]$') ~= nil

          if not check and string.find(selector, '[Name = "Fire"]', 1, true) then
            refusals += 1
            error("unsupported selector")
          end

          if not check and string.find(selector, '[Name = "Other"]', 1, true) then
            filtered += 1
          end

          if not string.find(selector, "^%s*>") then
            plain += 1
          end

          return harness.query(root, selector)
        end,
      })
      registry.register(stub("spin", { classifier = "Model:not(Model:has(> BasePart#Start):has(> BasePart#End))" }))
      registry.register(stub("mesh", { classifier = "Model:has(> BasePart#Start):has(> BasePart#End)" }))
      harness.reset()

      local workspace = harness.make("Workspace", harness.make("DataModel"))

      local function rigged(name: string): (Instance, Instance)
        local rig = harness.make("Model", workspace)
        local spin = harness.make("Model", workspace)

        rig.Name, spin.Name = name, name
        harness.make("Part", rig).Name = "Start"
        harness.make("Part", rig).Name = "End"

        return rig, spin
      end

      local fire, fireSpin = rigged("Fire")
      local other, otherSpin = rigged("Other")

      for _ = 1, 3 do
        expect(registry.of(fire).id).toBe("mesh")
        expect(registry.of(fireSpin).id).toBe("spin")
        expect(registry.of(other).id).toBe("mesh")
        expect(registry.of(otherSpin).id).toBe("spin")
      end

      expect(refusals).toBe(1)
      expect(filtered > 0).toBe(true)
      expect(plain).toBe(0)
    end)

    -- a custom classifier may lead its subject with a tag; spliced after a
    -- class it would be a spelling never asked of the engine before
    test("a classifier whose subject names no class is asked as written", function()
      registry.clear()

      local asked: { string } = {}

      registry.configure({
        query = function(root: Instance, selector: string)
          table.insert(asked, selector)
          return harness.query(root, selector)
        end,
      })
      registry.register(stub("tagged", { classifier = ".MyFx:has(> BasePart#Start)" }))
      harness.reset()

      local workspace = harness.make("Workspace", harness.make("DataModel"))
      local fx = harness.make("Model", workspace)

      fx.Name = "Fire"
      fx:AddTag("MyFx")
      harness.make("Part", fx).Name = "Start"

      expect(registry.of(fx).id).toBe("tagged")
      expect(table.concat(asked, "\n")).toBe(".MyFx:has(> BasePart#Start)")
    end)

    -- a list asks for any one of its selectors, so a missing first child
    -- rules nothing out and the query is asked
    test("a :has list is left to the query when its first child is missing", function()
      registry.clear()

      local asked: { string } = {}

      -- the harness's query reads no selector list, so this one only notes
      -- that it was asked
      registry.configure({
        query = function(_root: Instance, selector: string)
          table.insert(asked, selector)
          return {}
        end,
      })
      registry.register(stub("mesh", { classifier = "Model:has(> BasePart#Start, > BasePart#End)" }))
      harness.reset()

      local place = harness.make("DataModel")
      local workspace = harness.make("Workspace", place)
      local rig = harness.make("Model", workspace)

      harness.make("Part", rig).Name = "End"

      registry.of(rig)

      expect(#asked > 0).toBe(true)
    end)

    test("a filter the engine might read another way is left to the query", function()
      registry.clear()

      local asked = 0

      registry.configure({
        query = function(root: Instance, selector: string)
          -- the name filter's check is no answer to the attribute filter
          if not string.find(selector, '^> [%w_]+%[Name = ".*"%]$') then
            asked += 1
          end

          return harness.query(root, selector)
        end,
      })
      registry.register(stub("screen", { classifier = "BasePart[$Enabled=true]:not(.Shockwave >> BasePart)" }))
      harness.reset()

      local part = harness.make("Part", harness.make("Folder", harness.make("Folder")))

      part:SetAttribute("Enabled", "true")
      registry.of(part)

      expect(asked).toBe(1)
    end)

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
