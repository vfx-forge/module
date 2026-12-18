local harness = require("@tests/harness")
local test, expect = harness.test, harness.expect

local notices = require("@root/sdk/notices")

harness.suite(function()
  harness.describe("custom effect notices", function()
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
  end)
end)
