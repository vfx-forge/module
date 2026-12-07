local logger = require("@mod/logger")
local harness = require("@tests/harness")
local effects = require("@srv/effects")
local registry = require("@mod/registry")
local test, expect = harness.test, harness.expect

local facade = require("@root/sdk/v1/facade")
local notices = require("@root/sdk/notices")

const PLAIN = { string = true, number = true, Instance = true }

local function custom(id: string, emit: (sdk: any, ctx: any) -> ())
  registry.register({
    id = id,
    display = { name = `Shown {id}` },
    classifier = "Folder",
    attributes = {},
    properties = {},
    emit = function(ctx: any, attrs: any, props: any)
      facade.run(emit, ctx, attrs, props)
    end,
  })
end

local function fresh()
  registry.clear()
  registry.configure({ query = harness.query })
  harness.reset()
  effects.init({ setup = true } :: any)
end

-- every line the logger wrote while fn ran, told by how it was written
local function logged(fn: () -> ()): { { how: string, text: string } }
  const lines = {}
  const warn, brief = logger.warn, logger.brief

  logger.warn = function(text: string)
    table.insert(lines, { how = "warn", text = text })
  end

  logger.brief = function(text: string)
    table.insert(lines, { how = "brief", text = text })
  end

  const ok, err = pcall(fn)

  logger.warn, logger.brief = warn, brief

  assert(ok, tostring(err))

  return lines
end

-- fn run while a host listens, and the notices it took
local function listened(fn: () -> ()): ({ notices.Notice }, { { how: string, text: string } })
  const from = notices.count()
  const stop = notices.listen()
  local lines

  const ok, err = pcall(function()
    lines = logged(fn)
  end)

  const taken = notices.since(from)

  stop()
  assert(ok, tostring(err))

  return taken, lines
end

harness.suite(function()
  harness.describe("custom effect notices", function()
    test("with no host listening nothing is kept and each logs one short line naming the instance", function()
      fresh()

      custom("unheard", function(sdk: any, ctx: any)
        sdk.warn(ctx, "careful")
        error("broke")
      end)

      const folder = harness.make("Folder")
      const from = notices.count()
      const lines = logged(function()
        effects.emit(0, folder)
      end)

      expect(notices.count()).toBe(from)
      expect(#notices.since(0)).toBe(0)
      expect(#lines).toBe(2)
      expect(lines[1].how).toBe("brief")
      expect(lines[1].text).toBe(`Shown unheard warned on {folder:GetFullName()}. Careful`)
      expect(lines[2].how).toBe("brief")
      expect(string.find(lines[2].text, `Shown unheard failed on {folder:GetFullName()}.`, 1, true) ~= nil).toBe(true)
      expect(string.find(lines[2].text, "\n", 1, true)).toBe(nil)
    end)

    test("an sdk.warn is one notice of plain data and one short line, once per text and instance", function()
      fresh()

      custom("noted", function(sdk: any, ctx: any)
        sdk.warn(ctx, "noted cannot play here: no target found")
        sdk.warn(ctx, "noted cannot play here: no target found")
      end)

      const folder = harness.make("Folder")
      const taken, lines = listened(function()
        effects.emit(0, folder)
        effects.emit(0, folder)
      end)

      expect(#taken).toBe(1)
      expect(#lines).toBe(1)
      expect(lines[1].how).toBe("brief")
      expect(lines[1].text).toBe(`Shown noted can't play here on {folder:GetFullName()}. No target found`)

      const notice = taken[1]

      expect(notice.id).toBe("noted")
      expect(notice.level).toBe("warning")
      expect(notice.headline).toBe("Shown noted can't play here")
      expect(notice.body).toBe("No target found")
      expect(notice.path).toBe(folder:GetFullName())
      expect(notice.ref).toBe(folder)
      expect(table.isfrozen(notice)).toBe(true)
      expect(getmetatable(notice :: any)).toBe(nil)

      for _, value in notice :: any do
        expect(PLAIN[typeof(value)] == true).toBe(true)
      end
    end)

    test("a failure is one error notice of its first line, with no trace", function()
      fresh()

      custom("broken", function()
        error("boom")
      end)

      const folder = harness.make("Folder")
      const taken, lines = listened(function()
        effects.emit(0, folder)
        effects.emit(0, folder)
      end)

      expect(#taken).toBe(1)
      expect(#lines).toBe(1)
      expect(lines[1].how).toBe("brief")
      expect(taken[1].level).toBe("error")
      expect(taken[1].headline).toBe("Shown broken failed")
      expect(string.find(taken[1].body, "boom", 1, true) ~= nil).toBe(true)
      expect(string.find(taken[1].body, "\n", 1, true)).toBe(nil)
      expect(string.find(lines[1].text, "\n", 1, true)).toBe(nil)
    end)

    test("a warning's lead that names the effect again goes into its headline", function()
      const names = { "Ground Crack", "ground_crack", "GroundCrack" }

      local headline, body = notices.said(
        "Ground Crack",
        "GroundCrack cannot play here: Baseplate has studs or another surface, which a cut would lose",
        names
      )

      expect(headline).toBe("Ground Crack can't play here")
      expect(body).toBe("Baseplate has studs or another surface, which a cut would lose")

      headline, body = notices.said("Ground Crack", "ground_crack: the ground is too steep", names)

      expect(headline).toBe("Ground Crack warned")
      expect(body).toBe("The ground is too steep")

      headline, body = notices.said("Ground Crack", "can't play here: no ground below", names)

      expect(headline).toBe("Ground Crack can't play here")
      expect(body).toBe("No ground below")
    end)

    test("a warning's lead that names something else is kept whole", function()
      const names = { "Ground Crack", "GroundCrack" }

      local headline, body = notices.said("Ground Crack", "Baseplate cannot play here: it has studs", names)

      expect(headline).toBe("Ground Crack warned")
      expect(body).toBe("Baseplate cannot play here: it has studs")

      headline, body = notices.said("Ground Crack", "target missing: set Target", names)

      expect(headline).toBe("Ground Crack warned")
      expect(body).toBe("Target missing: set Target")

      headline, body = notices.said("Ground Crack", "no colon at all", names)

      expect(headline).toBe("Ground Crack warned")
      expect(body).toBe("No colon at all")
    end)

    test("a failure names the line of the effect's own module, and the module only when it is another", function()
      const source = "ReplicatedStorage.VFXForge.Effects.SparkBurst"

      local headline, body = notices.failed("Spark Burst", `{source}:42: attempt to index nil with 'Position'`, source)

      expect(headline).toBe("Spark Burst failed")
      expect(body).toBe("Line 42: attempt to index nil with 'Position'")

      _, body = notices.failed("Spark Burst", `{source}.helpers:7: bad arc`, source)

      expect(body).toBe("helpers line 7: bad arc")

      _, body = notices.failed("Spark Burst", "ReplicatedStorage.Shared.Math:3: overflow", source)

      expect(body).toBe("Math line 3: overflow")

      _, body = notices.failed("Spark Burst", `{source}:12: [Forge Emit API]: sdk.lock runs in emit only `, source)

      expect(body).toBe("Line 12: sdk.lock runs in emit only")

      _, body = notices.failed("Spark Burst", "thrown with no place", source)

      expect(body).toBe("Thrown with no place")

      _, body = notices.failed("Spark Burst", `{source}:9: a:1: b`, nil)

      expect(body).toBe("SparkBurst line 9: a:1: b")
    end)

    test("a failure raised inside the runtime keeps its place, but for an sdk refusal", function()
      const source = "ReplicatedStorage.Effects.Fire"
      const runtime = "ReplicatedStorage.ForgeVFX"

      local _, body =
        notices.failed("Fire", `{runtime}.sdk.v1.facade:812: attempt to index nil with 'Parent'`, source, runtime)

      expect(body).toBe("Attempt to index nil with 'Parent' (ForgeVFX facade:812)")

      _, body =
        notices.failed("Fire", `{runtime}.mod.logger:8: [Forge Emit API]: sdk.lock runs in emit only `, source, runtime)

      expect(body).toBe("sdk.lock runs in emit only")

      _, body = notices.failed("Fire", "ReplicatedStorage.ForgeVFXEffects.Fire:3: boom", nil, runtime)

      expect(body).toBe("Fire line 3: boom")

      _, body = notices.failed("Fire", "/home/me/forge-vfx/src/sdk/v1/facade:5: boom", nil, "/home/me/forge-vfx/src")

      expect(body).toBe("Boom (ForgeVFX facade:5)")
    end)

    test("a name in any script folds only a lead that is that name", function()
      const names = { "Огненный шар", "fireball", "火", "", "?", "  " }

      local headline, body = notices.said(
        "Огненный шар",
        "Предупреждение: слишком много частиц",
        names
      )

      expect(headline).toBe("Огненный шар warned")
      expect(body).toBe("Предупреждение: слишком много частиц")

      headline, body = notices.said(
        "Огненный шар",
        "Огненный шар: слишком много частиц",
        names
      )

      expect(headline).toBe("Огненный шар warned")
      expect(body).toBe("слишком много частиц")

      _, body = notices.said("火", "火: no ground", names)

      expect(body).toBe("No ground")

      _, body = notices.said("火", "水: no ground", names)

      expect(body).toBe("水: no ground")

      _, body = notices.said("?", "?: boom", { "?", "" })

      expect(body).toBe("?: boom")

      _, body = notices.said("?", "...: boom", { "?" })

      expect(body).toBe("...: boom")
    end)

    test("a lead that names only the instance the effect played on is kept", function()
      fresh()

      custom("leads", function(sdk: any, ctx: any)
        sdk.warn(ctx, "Attachment: no parent part")
      end)

      const attachment = harness.make("Folder")

      attachment.Name = "Attachment"

      const taken = listened(function()
        effects.emit(0, attachment)
      end)

      expect(#taken).toBe(1)
      expect(taken[1].body).toBe("Attachment: no parent part")
    end)

    test("an sdk call the author misused is told at the author's line, not the runtime's", function()
      fresh()

      local line = 0

      custom("misused", function(sdk: any, ctx: any)
        line = debug.info(1, "l") + 1
        sdk.warn(ctx, 5 :: any)
      end)

      const taken = listened(function()
        effects.emit(0, harness.make("Folder"))
      end)

      const module = string.match(debug.info(1, "s"), "([^%./\\]+)$")

      expect(#taken).toBe(1)
      expect(taken[1].headline).toBe("Shown misused failed")
      expect(taken[1].body).toBe(`{module} line {line}: sdk.warn takes a string, got number`)
    end)

    test("a headline always reads as the effect's, on one line and short", function()
      const name = notices.name(`VFX\nForge\0 {string.rep("x", 200)}`)

      expect(string.find(name, "%c")).toBe(nil)
      expect(#name <= notices.NAME_LIMIT).toBe(true)
      expect(string.sub(name, 1, 10)).toBe("VFX Forge ")
      expect(notices.name("   ")).toBe("?")
      expect(notices.name(5)).toBe("?")

      expect((notices.said("VFX Forge", "Your license expired", {}))).toBe("VFX Forge warned")
      expect((notices.failed("VFX Forge", "boom", nil))).toBe("VFX Forge failed")
    end)

    test("keeps the newest LIMIT notices and cuts a long text", function()
      const stop = notices.listen()
      const from = notices.count()

      for i = 1, notices.LIMIT + 10 do
        expect(notices.push("flood", "Flood", `notice {i}`, "Workspace.Part", nil, "warning")).toBe(true)
      end

      notices.push("long", "Long", string.rep("\u{e9}", notices.TEXT_LIMIT), "Workspace.Part", nil, "warning")

      const kept = notices.since(from)

      expect(#kept).toBe(notices.LIMIT)
      expect(kept[#kept].serial).toBe(notices.count())
      expect(kept[1].serial).toBe(notices.count() - notices.LIMIT + 1)
      expect(#kept[#kept].body <= notices.TEXT_LIMIT).toBe(true)
      expect(utf8.len(kept[#kept].body) ~= nil).toBe(true)

      stop()
    end)

    test("refuses what is not plain data", function()
      const stop = notices.listen()
      const from = notices.count()

      notices.push(
        {} :: any,
        function() end :: any,
        setmetatable({}, {
          __tostring = function()
            return "ran"
          end,
        }) :: any,
        newproxy(true) :: any,
        {} :: any,
        "error"
      )

      const notice = notices.since(from)[1]

      expect(notice.id).toBe("?")
      expect(notice.headline).toBe("?")
      expect(notice.body).toBe("")
      expect(notice.path).toBe("?")
      expect(notice.ref).toBe(nil)

      stop()
    end)

    test("the last host to stop clears the list and later pushes keep nothing", function()
      const first = notices.listen()
      const second = notices.listen()

      notices.push("x", "X", "kept", "Workspace.Part", nil, "warning")
      first()
      first()

      expect(notices.listening()).toBe(true)

      second()

      expect(notices.listening()).toBe(false)
      expect(#notices.since(0)).toBe(0)
      expect(notices.push("x", "X", "dropped", "Workspace.Part", nil, "warning")).toBe(false)
    end)
  end)
end)
