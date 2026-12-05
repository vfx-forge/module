const pool = require("@srv/pool")
const guard = require("@mod/guard")
const harness = require("@tests/harness")
const utility = require("@mod/utility")
const lifetime = require("@mod/lifetime")
const fake_pool = require("@tests/fake_pool")

const test, expect = harness.test, harness.expect

const LISTS = { Part = { "Transparency" }, Folder = {} }

-- an effect a sandbox has had its hands on: a script beside its emitter, one
-- deeper in a folder, and a folder stamped by a trip through a sandbox
const function planted(): (Instance, Instance)
  const part = harness.make("Part")
  const box = harness.make("Folder", part)

  part.Name = "Start"
  box.Name = "Box"
  box.Sandboxed = true
  harness.make("ParticleEmitter", part)
  harness.make("Script", part)
  harness.make("ModuleScript", box)

  return part, box
end

const function scripts(inst: Instance): number
  local count = 0

  for _, desc in inst:GetDescendants() do
    if desc:IsA("LuaSourceContainer") then
      count += 1
    end
  end

  return count
end

-- with the guard on for `body` alone, as only the plugin turns it on
const function guarded(body: () -> ())
  guard.on = true

  const ok, err = pcall(body)

  guard.on = false

  if not ok then
    error(err, 0)
  end
end

harness.suite(function()
  harness.describe("a guarded host's copies", function()
    test("keep every script and sandbox where no host turned the guard on, as a game's do", function()
      const part = planted()
      const copy = utility.clone(part)

      expect(scripts(copy)).toBe(2)
      expect((copy:FindFirstChild("Box") :: any).Sandboxed).toBe(true)
    end)

    test("hold no script and nothing sandboxed, and the source keeps its own", function()
      guarded(function()
        const part, box = planted()

        part.Archivable = false

        for _, copy in { utility.clone(part), guard.disarm(part:Clone()) } do
          expect(scripts(copy)).toBe(0)
          expect((copy:FindFirstChild("Box") :: any).Sandboxed).toBe(false)
          expect(copy:FindFirstChildOfClass("ParticleEmitter") ~= nil).toBe(true)
        end

        expect(scripts(part)).toBe(2)
        expect(box.Sandboxed).toBe(true)
      end)
    end)

    test("refuse a script as the copy itself", function()
      guarded(function()
        const ok = pcall(utility.clone, harness.make("Script"))

        expect(ok).toBe(false)
      end)
    end)

    test("come out of the pool whole, bare and single with no script or sandbox", function()
      guarded(function()
        const fake = fake_pool.start(LISTS)
        const part = planted()
        const holder = {}

        -- a child kept out of emits takes the copy the stripped way, each
        -- other child cloned on its own under a root made alone
        const frames = harness.make("Folder", part)

        frames:AddTag(utility.EMIT_EXCLUDE_TAG)

        const whole = pool.take(holder, part)
        const bare = pool.take(holder, part, false, true)

        for _, copy in { whole, bare } do
          expect(scripts(copy)).toBe(0)
          expect((copy:FindFirstChild("Box") :: any).Sandboxed).toBe(false)
        end

        -- a single a sandbox stamped while it was out, given back
        const stamped = harness.make("Part")
        const piece = {}
        const single = pool.take(piece, stamped, true)

        single.Sandboxed = true
        lifetime.releasePlain(piece)

        expect(single.Sandboxed).toBe(false)

        lifetime.releasePlain(holder)
        fake_pool.stop(fake)
      end)
    end)
  end)

  harness.describe("a guarded host's writes", function()
    const ENGINE = guard.engine

    -- the engine as a spec spells a class's write capabilities
    const function permits(writes: { [string]: { [string]: string } })
      guard.engine = {
        writes = function(class: string)
          return writes[class]
        end,
      }
    end

    test("reach any property where no host turned the guard on", function()
      const part = harness.make("Part")

      expect(guard.writable(part, "Sandboxed")).toBe(true)
      expect(guard.writable(harness.make("Script"), "Name")).toBe(true)
    end)

    test("reach only what any script may write, never a sandbox or a script", function()
      permits({
        Part = { Transparency = "Basic", Size = "", Locked = "PluginSecurity", Sandboxed = "Basic" },
        Folder = { Name = "Basic", Capabilities = "Basic", Parent = "Basic" },
        Script = { Name = "Basic", Enabled = "Basic" },
      })

      guarded(function()
        const part = harness.make("Part")
        const folder = harness.make("Folder")

        expect(guard.writable(part, "Transparency")).toBe(true)
        expect(guard.writable(part, "Size")).toBe(true)
        expect(guard.writable(part, "Locked")).toBe(false)
        expect(guard.writable(part, "NotAProperty")).toBe(false)

        -- whatever the engine says of them
        expect(guard.writable(part, "Sandboxed")).toBe(false)
        expect(guard.writable(folder, "Capabilities")).toBe(false)
        expect(guard.writable(folder, "Parent")).toBe(false)
        expect(guard.writable(harness.make("Script"), "Enabled")).toBe(false)

        -- a class the engine cannot describe
        expect(guard.writable(harness.make("Model"), "Name")).toBe(false)
      end)

      guard.engine = ENGINE
    end)

    test("leave a refused property as it was through a writer, as an animator writes", function()
      permits({ Folder = { Name = "Basic" } })

      guarded(function()
        const folder = harness.make("Folder") :: any
        const emit = lifetime.emit(nil)
        const fx = lifetime.effect(emit, 0, nil)

        folder.Sandboxed = true

        const refused = lifetime.write(fx, folder, "property", "Sandboxed", "keep")
        const named = lifetime.write(fx, folder, "property", "Name", "keep")

        expect(lifetime.set(refused, false)).toBe(false)
        expect(lifetime.set(named, "Renamed")).toBe(true)
        expect(folder.Sandboxed).toBe(true)
        expect(folder.Name).toBe("Renamed")

        lifetime.clear(emit)
      end)

      guard.engine = ENGINE
    end)
  end)
end)
