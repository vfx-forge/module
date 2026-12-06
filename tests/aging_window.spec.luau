local harness = require("@tests/harness")

local aging_common = require("@mod/common/aging")

local test, expect = harness.test, harness.expect

const RATE = 30
const STEP = 1 / 60

-- every birth's absolute index and time from `start` seconds to `stop`
const function run(index: number, carry: number, start: number, stop: number): { { index: number, time: number } }
  const found = {}
  const ages: { number } = {}

  local at = start

  while at < stop - 1e-9 do
    carry = aging_common.ticks(carry, RATE, STEP, ages)

    for _, age in ages do
      index += 1
      table.insert(found, { index = index, time = at + STEP - age })
    end

    at += STEP
  end

  return found
end

harness.suite(function()
  harness.describe("a window started late", function()
    test("a window started late draws what a run from 0 drew", function()
      const whole = run(0, 0, 0, 2)
      const count, carry = aging_common.skip(RATE, 1.5)
      const late = run(count, carry, 1.5, 2)

      const tail = {}

      for _, birth in whole do
        if birth.index > count then
          table.insert(tail, birth)
        end
      end

      expect(#late).toBe(#tail)
      expect(#late > 0).toBe(true)

      for i, birth in late do
        expect(birth.index).toBe(tail[i].index)
        expect(math.abs(birth.time - tail[i].time) < 1e-9).toBe(true)
      end
    end)

    test("a key draws the same for one seed and index and differently for another", function()
      expect(aging_common.keyed(7, 12):NextNumber()).toBe(aging_common.keyed(7, 12):NextNumber())
      expect(aging_common.keyed(7, 12):NextNumber() ~= aging_common.keyed(7, 13):NextNumber()).toBe(true)
      expect(aging_common.keyed(8, 12):NextNumber() ~= aging_common.keyed(7, 12):NextNumber()).toBe(true)
    end)
  end)
end)
