const knob = require("@mod/knob")
const mods = require("@mod/mods")
const reader = require("@mod/reader")
const harness = require("@tests/harness")

const test, expect = harness.test, harness.expect
const Instance = harness.datatypes.Instance

const SEED = 11
const NAMES = { "Count", "Delay", "Latch", "Taper", "Width", "Spread" }

const function noop() end

-- every row ranged from 0 to 1, so each draws from the read's generator
const function rowsOf(names: { string }): { [string]: any }
  const rows = {}

  for _, name in names do
    rows[name] = knob(0):ranged()
  end

  return rows
end

const function module(attributes: { [string]: any })
  return {
    id = "order_stub",
    display = { name = "Stub" },
    classifier = "Part",
    attributes = attributes,
    properties = {},
    emit = noop,
  }
end

const function stored(names: { string }): Instance
  const obj = Instance.new("Part")

  for _, name in names do
    obj:SetAttribute(name, 0)
    obj:SetAttribute(knob.maxOf(name), 1)
  end

  return obj
end

-- one emit's read under one seed
const function read(m: any, obj: Instance): any
  mods.random = Random.new(SEED)

  const ok, attrs = pcall(reader.resolve, m, { ref = obj, obj = obj, scope = {} })

  mods.random = nil

  if not ok then
    error(attrs, 0)
  end

  return attrs
end

const function hashOrder(t: { [string]: any }): string
  const out = {}

  for name in t do
    table.insert(out, name)
  end

  return table.concat(out, ",")
end

harness.suite(function()
  harness.describe("the order a read draws its rows in", function()
    test("is the same however the rows table was built", function()
      const forward = {}
      const backward = {}

      for i = 1, #NAMES do
        forward[NAMES[i]] = knob(0):ranged()
      end

      for i = #NAMES, 1, -1 do
        backward[NAMES[i]] = knob(0):ranged()
      end

      -- the two tables walk in different orders, or this case proves nothing
      expect(hashOrder(forward) ~= hashOrder(backward)).toBe(true)

      const obj = stored(NAMES)
      const a = read(module(forward), obj)
      const b = read(module(backward), obj)
      const frozen = read(module(table.freeze(rowsOf(NAMES))), obj)

      for _, name in NAMES do
        expect(`{name} {b[name]}`).toBe(`{name} {a[name]}`)
        expect(`{name} {frozen[name]}`).toBe(`{name} {a[name]}`)
      end
    end)

    test("keeps every draw where it was when a row named after them is added", function()
      const grown = table.clone(NAMES)

      table.insert(grown, "Zigzag")

      -- the added row moves Latch in the table's own walk, or this case
      -- proves nothing
      const before = hashOrder(rowsOf(NAMES))
      const after = string.gsub(hashOrder(rowsOf(grown)), ",?Zigzag", "")

      expect(after ~= before).toBe(true)

      const obj = stored(grown)
      const old = read(module(table.freeze(rowsOf(NAMES))), obj)
      const new = read(module(table.freeze(rowsOf(grown))), obj)

      -- the accepted trade of an order fixed by name: an added row whose name
      -- sorts ahead of some of them still moves the draws of every row after it
      for _, name in NAMES do
        expect(`{name} {new[name]}`).toBe(`{name} {old[name]}`)
      end
    end)
  end)
end)
