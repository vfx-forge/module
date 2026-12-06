local turns = require("@mod/common/turns")
local harness = require("@tests/harness")

local test, expect = harness.test, harness.expect

-- the longest any of `n` particles goes without a fresh copy, over `frames`
-- frames served `capacity(frame)` a frame, some dying as they go
local function longestWait(n: number, frames: number, capacity: (frame: number) -> number, random: Random): number
  const served: { number } = table.create(n, 0)
  const last: { number } = table.create(n, 0)
  local longest = 0

  for frame = 1, frames do
    const order = turns.order(served)

    for k = 1, math.min(capacity(frame), #order) do
      const i = order[k]

      served[i] = frame
    end

    for i = 1, #served do
      if served[i] == frame then
        longest = math.max(longest, frame - last[i])
        last[i] = frame
      else
        longest = math.max(longest, frame - last[i])
      end
    end

    if #served > 1 and random:NextNumber() < 0.05 then
      const gone = random:NextInteger(1, #served)

      table.remove(served, gone)
      table.remove(last, gone)
    end
  end

  return longest
end

-- the most frames in a row any of the emitters with `loads` goes unreached, a frame
-- giving out `capacity` and an emitter reached taking its whole load from
-- what is left
local function longestUnreached(loads: { number }, capacity: number, frames: number): number
  const served: { number } = table.create(#loads, 0)
  local longest = 0

  for frame = 1, frames do
    const order = turns.order(served)
    local left = capacity

    for _, i in order do
      if left <= 0 then
        break
      end

      served[i] = frame
      left -= loads[i]
    end

    for i = 1, #served do
      longest = math.max(longest, frame - served[i])
    end
  end

  return longest
end

harness.suite(function()
  test("a handover under any overload gives every particle a copy within ceil(n / c) frames", function()
    const random = Random.new(11)

    for _ = 1, 200 do
      const n = random:NextInteger(1, 1200)
      const low = random:NextInteger(1, math.max(1, n))
      const high = low + random:NextInteger(0, low)
      const wait = longestWait(n, 120, function()
        return random:NextInteger(low, high)
      end, random)

      expect(wait <= math.ceil(n / low)).toBe(true)
    end

    expect(longestWait(1000, 60, function()
      return 200
    end, Random.new(3)) <= 5).toBe(true)
  end)

  test(
    "an emitter over the whole budget leaves every other emitter reached at least once in as many frames as there are emitters",
    function()
      const random = Random.new(5)

      expect(longestUnreached({ 400, 10, 10 }, 200, 60) <= 2).toBe(true)

      for _ = 1, 200 do
        const loads = {}

        for i = 1, random:NextInteger(1, 8) do
          loads[i] = random:NextInteger(1, 600)
        end

        expect(longestUnreached(loads, random:NextInteger(1, 300), 80) <= #loads - 1).toBe(true)
      end
    end
  )

  test("those served on the same frame keep their own order, the youngest first", function()
    expect(turns.order({ 4, 4, 4 })).toEqual({ 1, 2, 3 })
    expect(turns.order({ 5, 3, 5, 3, 4 })).toEqual({ 2, 4, 5, 1, 3 })
    expect(turns.order({})).toEqual({})
  end)
end)
