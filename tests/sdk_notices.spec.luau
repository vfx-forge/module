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
  const from = notices.count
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
    test("with no host listening nothing is kept and the warning logs as it always has", function()
      fresh()

      custom("unheard", function(sdk: any, ctx: any)
        sdk.warn(ctx, "careful")
        error("broke")
      end)

      const from = notices.count
      const lines = logged(function()
        effects.emit(0, harness.make("Folder"))
      end)

      expect(notices.count).toBe(from)
      expect(#notices.since(0)).toBe(0)
      expect(#lines).toBe(2)
      expect(lines[1].how).toBe("warn")
      expect(lines[2].how).toBe("warn")
    end)

    test("an sdk.warn is one notice of plain data and one short line, once per text and instance", function()
      fresh()

      custom("noted", function(sdk: any, ctx: any)
        sdk.warn(ctx, "no target found")
        sdk.warn(ctx, "no target found")
      end)

      const folder = harness.make("Folder")
      const taken, lines = listened(function()
        effects.emit(0, folder)
        effects.emit(0, folder)
      end)

      expect(#taken).toBe(1)
      expect(#lines).toBe(1)
      expect(lines[1].how).toBe("brief")
      expect(string.find(lines[1].text, ": no target found", 1, true) ~= nil).toBe(true)

      const notice = taken[1]

      expect(notice.id).toBe("noted")
      expect(notice.name).toBe("Shown noted")
      expect(notice.level).toBe("warning")
      expect(notice.text).toBe("no target found")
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
      expect(string.find(taken[1].text, "boom", 1, true) ~= nil).toBe(true)
      expect(string.find(taken[1].text, "\n", 1, true)).toBe(nil)
      expect(string.find(lines[1].text, "\n", 1, true)).toBe(nil)
    end)

    test("keeps the newest LIMIT notices and cuts a long text", function()
      const stop = notices.listen()
      const from = notices.count

      for i = 1, notices.LIMIT + 10 do
        expect(notices.push("flood", nil, "Workspace.Part", nil, `notice {i}`, "warning")).toBe(true)
      end

      notices.push("long", nil, "Workspace.Part", nil, string.rep("\u{e9}", notices.TEXT_LIMIT), "warning")

      const kept = notices.since(from)

      expect(#kept).toBe(notices.LIMIT)
      expect(kept[#kept].serial).toBe(notices.count)
      expect(kept[1].serial).toBe(notices.count - notices.LIMIT + 1)
      expect(#kept[#kept].text <= notices.TEXT_LIMIT).toBe(true)
      expect(utf8.len(kept[#kept].text) ~= nil).toBe(true)

      stop()
    end)

    test("refuses what is not plain data", function()
      const stop = notices.listen()
      const from = notices.count

      notices.push(
        {} :: any,
        function() end :: any,
        newproxy(true) :: any,
        {} :: any,
        setmetatable({}, {
          __tostring = function()
            return "ran"
          end,
        }) :: any,
        "error"
      )

      const notice = notices.since(from)[1]

      expect(notice.id).toBe("?")
      expect(notice.name).toBe("?")
      expect(notice.path).toBe("?")
      expect(notice.ref).toBe(nil)
      expect(notice.text).toBe("")

      stop()
    end)

    test("the last host to stop clears the list and later pushes keep nothing", function()
      const first = notices.listen()
      const second = notices.listen()

      notices.push("x", nil, "Workspace.Part", nil, "kept", "warning")
      first()
      first()

      expect(notices.listening()).toBe(true)

      second()

      expect(notices.listening()).toBe(false)
      expect(#notices.since(0)).toBe(0)
      expect(notices.push("x", nil, "Workspace.Part", nil, "dropped", "warning")).toBe(false)
    end)
  end)
end)
