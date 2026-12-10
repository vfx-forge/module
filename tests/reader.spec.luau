local mod = require("@mod/mod")
local attr = require("@mod/attributes")
local mods = require("@mod/mods")
local knob = require("@mod/knob")
local codec = require("@mod/modifier_codec")
local frame = require("@mod/modifier_frame")
local value = require("@mod/value")
local lerp = require("@mod/lerp")
local reader = require("@mod/reader")
local harness = require("@tests/harness")
local test, expect = harness.test, harness.expect
local Vector3 = harness.datatypes.Vector3
local Instance = harness.datatypes.Instance
local NumberRange = harness.datatypes.NumberRange
local Color3 = harness.datatypes.Color3
local ColorSequence = harness.datatypes.ColorSequence
local ColorSequenceKeypoint = harness.datatypes.ColorSequenceKeypoint

frame.configure(harness.fakeEncoding, harness.fakeCompression)

local EPSILON = 1e-9

local function near(a: number, b: number): boolean
  return math.abs(a - b) < EPSILON
end

local function tween(startV: any, finishV: any, duration: number?)
  return { kind = "tween", chain = false, duration = duration, start = value.lit(startV), finish = value.lit(finishV) }
end

local function framed(obj: Instance, source: string, name: string, queue: { any })
  obj:SetAttribute(mods.attrName(source, name), frame.frame(codec.encode({ v = 1, queue = queue })))
end

local function framedLanes(obj: Instance, source: string, name: string, lanes: { [string]: { any } })
  obj:SetAttribute(mods.attrName(source, name), frame.frame(codec.encode({ v = 2, lanes = lanes })))
end

local function noop() end

-- a module built per case, so every case owns its rows
local function module(attributes: { [string]: any }, properties: { [string]: any }?, duration: any?)
  return {
    id = "stub",
    display = { name = "Stub" },
    classifier = "Part",
    attributes = attributes,
    properties = properties or {},
    duration = duration,
    emit = noop,
  }
end

local function ctxFor(obj: Instance)
  return { ref = obj, obj = obj }
end

-- lune stores no instance in an attribute, so an instance row's live read and
-- the probe that unwraps what it hands back are replaced per case: a handle is
-- a table naming its target, and every target counts as in the place
local function handleOf(target: Instance)
  return { handle = true, target = target }
end

local FAKE_PROBE = {
  kind = function(v: any)
    if type(v) == "table" and v.handle then
      return "InstanceHandle"
    end

    return typeof(v)
  end,
  get = function(v: any)
    return v.target
  end,
  alive = function()
    return true
  end,
  isA = function(inst: Instance, class: string)
    return inst:IsA(class)
  end,
}

local function withLive(live: { [any]: { [string]: any } }, fn: () -> any)
  local realLive, realProbe = reader.liveOf, reader.probe

  reader.liveOf = function(ref: Instance, name: string)
    local stored = live[ref]

    return if stored then stored[name] else nil
  end

  reader.probe = FAKE_PROBE

  local ok, out = pcall(fn)

  reader.liveOf, reader.probe = realLive, realProbe

  if not ok then
    error(out, 0)
  end

  return out
end

harness.suite(function()
  harness.describe("plain rows", function()
    test("a stored value beats an alias, an alias beats a rule, a rule beats the default", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("Old", 4)

      local m = module({
        A = knob(1):aliases("Old"),
        B = knob(function()
          return 9
        end),
        C = knob(2),
      })

      obj:SetAttribute("C", 7)

      local attrs = reader.resolve(m, ctxFor(obj))

      expect(attrs.A).toBe(4)
      expect(attrs.B).toBe(9)
      expect(attrs.C).toBe(7)
    end)

    test("a rule is called with ctx, attrs and props and may read other rows", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("A", 3)

      local seen = {}

      local m = module({
        A = knob(0),
        B = knob(function(ctx, attrs, props)
          seen.ctx, seen.props = ctx, props
          return attrs.A * 2
        end),
      })

      local ctx = ctxFor(obj)
      local attrs, props = reader.resolve(m, ctx)

      expect(seen.ctx).toBe(ctx)
      expect(seen.props).toBe(props)
      expect(attrs.B).toBe(6)
    end)

    test("a number stored for a range row reads as a degenerate range", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("D", 2)

      local attrs = reader.resolve(module({ D = knob(NumberRange.new(1, 1)) }), ctxFor(obj))

      expect(attrs.D.Min).toBe(2)
      expect(attrs.D.Max).toBe(2)
    end)

    test("bounds clamp what was stored", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("A", 50)

      local attrs = reader.resolve(module({ A = knob(1):min(0):max(10) }), ctxFor(obj))

      expect(attrs.A).toBe(10)
    end)

    test("a stored value of another kind falls back and warns once", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("A", "no")

      local m = module({ A = knob(1) })

      local warnings = harness.captureWarnings(function()
        expect(reader.resolve(m, ctxFor(obj)).A).toBe(1)
        expect(reader.resolve(m, ctxFor(obj)).A).toBe(1)
      end)

      expect(#warnings).toBe(1)
    end)

    test("an unusable stored number rests at the fallback without a warning", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("A", 0 / 0)
      obj:SetAttribute("B", math.huge)

      local m = module({
        A = knob(1),
        B = knob(function()
          return 3
        end),
      })

      local attrs
      local warnings = harness.captureWarnings(function()
        attrs = reader.resolve(m, ctxFor(obj))
      end)

      expect(attrs.A).toBe(1)
      expect(attrs.B).toBe(3)
      expect(#warnings).toBe(0)
    end)

    test("a number stored as text reads as the number it spells", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("A", "2.5")
      obj:SetAttribute("B", "5")
      obj:SetAttribute("R", "2")

      local m = module({
        A = knob(1):min(0),
        B = knob(function()
          return 1
        end),
        R = knob(NumberRange.new(0, 1)),
      })

      local attrs
      local warnings = harness.captureWarnings(function()
        attrs = reader.resolve(m, ctxFor(obj))
      end)

      expect(attrs.A).toBe(2.5)
      expect(attrs.B).toBe(5)
      expect(attrs.R.Min).toBe(2)
      expect(attrs.R.Max).toBe(2)
      expect(#warnings).toBe(0)
    end)

    test("text stored on a text row stays text, a number it spells included", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("A", "7")
      obj:SetAttribute("B", "1")

      local m = module({
        A = knob("x"),
        B = knob("a"):options({ "a", "1" }),
      })

      local attrs = reader.resolve(m, ctxFor(obj))

      expect(attrs.A).toBe("7")
      expect(attrs.B).toBe("1")
    end)

    test("a readonly row ignores what was stored", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("A", 5)

      local m = module({
        A = knob(function()
          return 2
        end):readonly(function()
          return true
        end),
      })

      expect(reader.resolve(m, ctxFor(obj)).A).toBe(2)
    end)

    test("a value outside the options falls back", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("Mode", "z")

      expect(reader.resolve(module({ Mode = knob("x"):options({ "x", "y" }) }), ctxFor(obj)).Mode).toBe("x")
    end)

    test("hidden is never evaluated by the runtime", function()
      local obj = Instance.new("Part")

      local m = module({
        A = knob(1):hidden(function()
          error("hidden ran")
        end),
      })

      expect(reader.resolve(m, ctxFor(obj)).A).toBe(1)
    end)

    test("a property row takes the instance's property, and its default only when there is none", function()
      local obj = Instance.new("Part")
      obj.Transparency = 0.25

      local _, props = reader.resolve(module({}, { Transparency = knob(), Nothing = knob(4) }), ctxFor(obj))

      expect(props.Transparency).toBe(0.25)
      expect(props.Nothing).toBe(4)
    end)

    test("an attribute of a property row's name shadows the property", function()
      local obj = Instance.new("Part")
      obj.Transparency = 0.25
      obj:SetAttribute("Transparency", 0.75)

      local _, props = reader.resolve(module({}, { Transparency = knob() }), ctxFor(obj))

      expect(props.Transparency).toBe(0.75)
    end)

    test("the result is frozen and carries no metatable", function()
      local attrs, props = reader.resolve(module({ A = knob(1) }), ctxFor(Instance.new("Part")))

      expect(table.isfrozen(attrs)).toBe(true)
      expect(table.isfrozen(props)).toBe(true)
      expect(getmetatable(attrs)).toBe(nil)
      expect(getmetatable(props)).toBe(nil)
      expect(attrs.Missing).toBe(nil)
    end)

    test("a rule reaches the side it asks for, whichever table it came through", function()
      local obj = Instance.new("Part")
      obj.Transparency = 0.25

      local m = module({
        A = knob(function(_, _, props)
          return props.Transparency * 4
        end),
      }, {
        Transparency = knob(),
        Nothing = knob(function(_, attrs)
          return attrs.A + 1
        end),
      })

      local attrs, props = reader.resolve(m, ctxFor(obj))

      expect(attrs.A).toBe(1)
      expect(props.Transparency).toBe(0.25)
      expect(props.Nothing).toBe(2)
    end)

    test("an attribute row and a property row of one name are not each other", function()
      local obj = Instance.new("Part")
      obj.Transparency = 0.5

      local m = module({
        Transparency = knob(function(_, _, props)
          return props.Transparency + 1
        end),
      }, {
        Transparency = knob(),
      })

      local attrs, props = reader.resolve(m, ctxFor(obj))

      expect(props.Transparency).toBe(0.5)
      expect(attrs.Transparency).toBe(1.5)
    end)

    test("a row defined in terms of itself errors", function()
      local m = module({
        A = knob(function(_, attrs)
          return attrs.A
        end),
      })

      expect(function()
        reader.resolve(m, ctxFor(Instance.new("Part")))
      end).toThrow()
    end)

    test("the source seam replaces what is walked", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("A", 1)

      reader.source = function()
        return { A = 7 }
      end

      -- a module seam restored inside the body leaks into every case after it
      -- when the body throws, so the throw is carried past the restore
      local ok, err = pcall(function()
        expect(reader.resolve(module({ A = knob(0) }), ctxFor(obj)).A).toBe(7)
      end)

      reader.source = reader.defaultSource

      if not ok then
        error(err, 0)
      end
    end)
  end)

  harness.describe("instance rows", function()
    test("a row reads the target its live attribute holds, under an alias too", function()
      local obj = Instance.new("Part")
      local target = Instance.new("Attachment")
      local m = module({
        Target = knob():instance({ "Attachment" }),
        Old = knob():instance():aliases("Before"),
      })

      local attrs = withLive({ [obj] = { Target = handleOf(target), Before = handleOf(target) } }, function()
        return reader.resolve(m, ctxFor(obj))
      end)

      expect(attrs.Target).toBe(target)
      expect(attrs.Old).toBe(target)
    end)

    test("a target of a class the row does not take reads nil", function()
      local obj = Instance.new("Part")
      local m = module({ Target = knob():instance({ "BasePart" }) })

      local attrs = withLive({ [obj] = { Target = handleOf(Instance.new("Attachment")) } }, function()
        return reader.resolve(m, ctxFor(obj))
      end)

      expect(attrs.Target).toBe(nil)
    end)

    test("a readonly row ignores the target stored, reading nil as it has no fallback", function()
      local obj = Instance.new("Part")
      local m = module({
        Target = knob():instance():readonly(function()
          return true
        end),
      })

      local attrs = withLive({ [obj] = { Target = handleOf(Instance.new("Attachment")) } }, function()
        return reader.resolve(m, ctxFor(obj))
      end)

      expect(attrs.Target).toBe(nil)
    end)

    test("a value of another kind reads nil and warns once", function()
      local obj = Instance.new("Part")
      local m = module({ Target = knob():instance() })

      local warnings = harness.captureWarnings(function()
        withLive({ [obj] = { Target = "Part" } }, function()
          expect(reader.resolve(m, ctxFor(obj)).Target).toBe(nil)
          expect(reader.resolve(m, ctxFor(obj)).Target).toBe(nil)
        end)
      end)

      expect(#warnings).toBe(1)
    end)

    test("the walked map is never read for one", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("Target", "Part")

      local m = module({ Target = knob():instance() })

      local warnings = harness.captureWarnings(function()
        withLive({}, function()
          expect(reader.resolve(m, ctxFor(obj)).Target).toBe(nil)
        end)
      end)

      expect(#warnings).toBe(0)
    end)

    test("clones of a cached template each read their own target", function()
      local template = Instance.new("Part")
      template:SetAttribute("Count", 7)
      attr.cache(template)

      local first, second = template:Clone(), template:Clone()
      local firstTarget, secondTarget = Instance.new("Attachment"), Instance.new("Attachment")
      local m = module({ Count = knob(4), Target = knob():instance() })

      expect(attr.cached(first) ~= nil).toBe(true)

      local live = {
        [first] = { Target = handleOf(firstTarget) },
        [second] = { Target = handleOf(secondTarget) },
      }

      withLive(live, function()
        local a = reader.resolve(m, ctxFor(first))
        local b = reader.resolve(m, ctxFor(second))

        expect(a.Count).toBe(7)
        expect(b.Count).toBe(7)
        expect(a.Target).toBe(firstTarget)
        expect(b.Target).toBe(secondTarget)
      end)
    end)
  end)

  harness.describe("duration", function()
    test("ctx.duration is the module's rule, or one", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("Length", 3)

      local ctx = ctxFor(obj)
      reader.resolve(
        module({ Length = knob(1) }, nil, function(_, attrs)
          return attrs.Length
        end),
        ctx
      )

      expect(ctx.duration).toBe(3)

      local plain = ctxFor(obj)
      reader.resolve(module({}), plain)

      expect(plain.duration).toBe(1)
    end)

    test("a duration rule that asks a mod row for a piece reaches itself and errors", function()
      local m = module({ Life = knob(1):mod() }, nil, function(_, attrs)
        return attrs.Life(2).duration
      end)

      expect(function()
        reader.resolve(m, ctxFor(Instance.new("Part")))
      end).toThrow()
    end)

    test("the duration rule may read a mod row's own value", function()
      local ctx = ctxFor(Instance.new("Part"))
      local attrs = reader.resolve(
        module({ Life = knob(NumberRange.new(2, 3)):mod() }, nil, function(_, a)
          return a.Life.value.Max
        end),
        ctx
      )

      expect(ctx.duration).toBe(3)
      expect(attrs.Life.duration).toBe(3)
    end)
  end)

  harness.describe("mod rows", function()
    test("nothing authored rests at the value", function()
      local attrs = reader.resolve(module({ A = knob(2):mod() }), ctxFor(Instance.new("Part")))

      expect(attrs.A.animated).toBe(false)
      expect(attrs.A.at(0)).toBe(2)
      expect(attrs.A.value).toBe(2)
    end)

    test("a framed queue animates over its own duration", function()
      local obj = Instance.new("Part")
      framed(obj, "attribute", "A", { tween(0, 10, 4) })

      local attrs = reader.resolve(module({ A = knob(2):mod() }), ctxFor(obj))

      expect(attrs.A.animated).toBe(true)
      expect(attrs.A.duration).toBe(4)
      expect(near(attrs.A.at(2), 5)).toBe(true)
      expect(attrs.A.value).toBe(2)
    end)

    test("a color sequence row plays its lane between two sequences", function()
      local white = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
        ColorSequenceKeypoint.new(1, Color3.new(1, 1, 1)),
      })
      local red = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.new(1, 0, 0)),
        ColorSequenceKeypoint.new(1, Color3.new(1, 0, 0)),
      })
      local blue = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.new(0, 0, 1)),
        ColorSequenceKeypoint.new(1, Color3.new(0, 0, 1)),
      })

      local obj = Instance.new("Part")
      obj:SetAttribute("Gradient", white)
      framed(obj, "attribute", "Gradient", { tween(red, blue, 4) })

      local attrs = reader.resolve(module({ Gradient = knob(white):mod() }), ctxFor(obj))
      local track = attrs.Gradient
      local middle = track.at(2)

      expect(track.animated).toBe(true)
      expect(track.value).toBe(white)
      expect(typeof(middle)).toBe("ColorSequence")
      expect(middle).toBe(lerp.ColorSequence(red, blue, 0.5))

      -- the end is read back through oklab, so it lands on blue within a hair
      for i, kp in track.at(4).Keypoints do
        local want = blue.Keypoints[i]

        expect(kp.Time).toBe(want.Time)
        expect(math.abs(kp.Value.R - want.Value.R) < 1e-6).toBe(true)
        expect(math.abs(kp.Value.G - want.Value.G) < 1e-6).toBe(true)
        expect(math.abs(kp.Value.B - want.Value.B) < 1e-6).toBe(true)
      end
    end)

    test("a queue naming no duration runs over the effect's", function()
      local obj = Instance.new("Part")
      framed(obj, "attribute", "A", { tween(0, 10) })

      local attrs = reader.resolve(
        module({ A = knob(2):mod() }, nil, function()
          return 8
        end),
        ctxFor(obj)
      )

      expect(attrs.A.duration).toBe(8)
    end)

    test("a queue under an alias is found", function()
      local obj = Instance.new("Part")
      framed(obj, "attribute", "Old_Name", { tween(0, 10, 4) })

      local attrs = reader.resolve(module({ NewName = knob(2):aliases("Old_Name"):mod() }), ctxFor(obj))

      expect(attrs.NewName.animated).toBe(true)
    end)

    test("a queue found under an alias chains from the value stored under that alias", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("Length_Scale", 2)
      framed(obj, "attribute", "Length_Scale", { { kind = "tween", chain = true, finish = value.lit(5) } })

      local attrs = reader.resolve(module({ LengthScale = knob(1):aliases("Length_Scale"):mod() }), ctxFor(obj))
      local track = attrs.LengthScale

      expect(track.animated).toBe(true)
      expect(near(track.at(0), 2)).toBe(true)
      expect(near(track.at(track.duration), 5)).toBe(true)
    end)

    test("a range stored on a scalar mod row draws inside it and warns about nothing", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("Speed", NumberRange.new(2, 3))

      local m = module({ Speed = knob(1):mod() })

      local warnings = harness.captureWarnings(function()
        local drawn = reader.resolve(m, ctxFor(obj)).Speed.at(0)

        expect(typeof(drawn)).toBe("number")
        expect(drawn >= 2 and drawn <= 3).toBe(true)
      end)

      expect(#warnings).toBe(0)
    end)

    test("an old quad folds in, and a half quad is completed from the row's state", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("A_Start", 1)
      obj:SetAttribute("A_End", 3)
      obj:SetAttribute("B_End", 3)

      local attrs = reader.resolve(module({ A = knob(0):mod(), B = knob(9):mod() }), ctxFor(obj))

      expect(near(attrs.A.at(0), 1)).toBe(true)
      expect(near(attrs.A.at(attrs.A.duration), 3)).toBe(true)
      expect(near(attrs.B.at(0), 9)).toBe(true)
      expect(near(attrs.B.at(attrs.B.duration), 3)).toBe(true)
    end)

    test("a property row's queue found under an alias still chains from the property", function()
      local obj = Instance.new("Part")
      obj.Transparency = 0.5
      framed(obj, "property", "Transparency_Old", { { kind = "tween", chain = true, finish = value.lit(1) } })

      local _, props =
        reader.resolve(module({}, { Transparency = knob():aliases("Transparency_Old"):mod() }), ctxFor(obj))
      local track = props.Transparency

      expect(track.animated).toBe(true)
      expect(near(track.at(0), 0.5)).toBe(true)
      expect(near(track.at(track.duration), 1)).toBe(true)
    end)

    test("a property row finds a queue framed on the attribute side", function()
      local obj = Instance.new("Part")
      obj.Transparency = 0.5
      framed(obj, "attribute", "Transparency", { tween(0, 1, 2) })

      local _, props = reader.resolve(module({}, { Transparency = knob():mod() }), ctxFor(obj))

      expect(props.Transparency.animated).toBe(true)
      expect(props.Transparency.duration).toBe(2)
    end)

    test("a property row folds an old attribute quad on its name", function()
      local obj = Instance.new("Part")
      obj.Transparency = 0.5
      obj:SetAttribute("Transparency_End", 1)

      local _, props = reader.resolve(module({}, { Transparency = knob():mod() }), ctxFor(obj))

      expect(near(props.Transparency.at(0), 0.5)).toBe(true)
      expect(near(props.Transparency.at(props.Transparency.duration), 1)).toBe(true)
    end)

    test("a property row folds an attribute-tagged legacy child", function()
      local obj = Instance.new("Part")
      obj.Transparency = 0.5

      local child = Instance.new("RayValue")
      child.Name = "Transparency"
      child:AddTag("AttributeTweener")
      child:SetAttribute("_START_VALUE", 0)
      child:SetAttribute("_END_VALUE", 1)
      child:SetAttribute("Duration", 2)
      child.Parent = obj

      local _, props = reader.resolve(module({}, { Transparency = knob():mod() }), ctxFor(obj))

      expect(props.Transparency.animated).toBe(true)
      expect(props.Transparency.duration).toBe(2)
    end)

    test("a default modifier runs when no queue exists, and an empty queue on its lane silences it", function()
      local obj = Instance.new("Part")
      local m = module({ A = knob(0):mod(mod.to(1)) }, nil, function()
        return 2
      end)

      local attrs = reader.resolve(m, ctxFor(obj))

      expect(attrs.A.animated).toBe(true)
      expect(attrs.A.duration).toBe(2)
      expect(near(attrs.A.at(0), 0)).toBe(true)
      expect(near(attrs.A.at(2), 1)).toBe(true)

      framed(obj, "attribute", "A", {})

      local silenced = reader.resolve(m, ctxFor(obj))

      expect(silenced.A.animated).toBe(false)
      expect(silenced.A.at(0)).toBe(0)
    end)

    test("an inert framed queue on the default's lane silences the default modifier", function()
      local obj = Instance.new("Part")
      framed(obj, "attribute", "A", { { kind = "sequence", chain = false } })

      local attrs = reader.resolve(module({ A = knob(0):mod(mod.to(1)) }), ctxFor(obj))

      expect(attrs.A.animated).toBe(false)
      expect(attrs.A.at(0)).toBe(0)
    end)

    -- the empty payload the plugin writes when a row's modifiers are cleared
    -- names no lane, so it leaves the row as if nothing were stored
    test("a framed map naming no lane plays the default modifier", function()
      local obj = Instance.new("Part")
      framedLanes(obj, "attribute", "A", {})

      local m = module({ A = knob(0):mod(mod.to(1)) }, nil, function()
        return 2
      end)

      local attrs = reader.resolve(m, ctxFor(obj))

      expect(attrs.A.animated).toBe(true)
      expect(near(attrs.A.at(0), 0)).toBe(true)
      expect(near(attrs.A.at(2), 1)).toBe(true)
    end)

    test("a framed map on another lane leaves the default modifier running", function()
      local obj = Instance.new("Part")
      framedLanes(obj, "attribute", "A", { ["end"] = { tween(5, 6, 1) } })

      local m = module({ A = knob(0):mod(mod.to(1):duration(1)) }, nil, function()
        return 4
      end)

      local attrs = reader.resolve(m, ctxFor(obj))
      local midway = attrs.A.at(0.5)

      expect(attrs.A.has("start")).toBe(true)
      expect(attrs.A.has("end")).toBe(true)
      expect(near(attrs.A.at(0), 0)).toBe(true)
      expect(midway > 0 and midway < 1).toBe(true)
      expect(near(attrs.A.at(2), 1)).toBe(true)
      expect(near(attrs.A.at(3.5), 5.5)).toBe(true)
    end)

    test("a framed map silencing one lane of a two-lane default keeps the other", function()
      local obj = Instance.new("Part")
      framedLanes(obj, "attribute", "A", { start = {} })

      local m = module(
        { A = knob(0):mod(mod.from(0.9):duration(1), mod.to(1):duration(1):lane("end")) },
        nil,
        function()
          return 4
        end
      )

      local attrs = reader.resolve(m, ctxFor(obj))

      expect(attrs.A.has("start")).toBe(false)
      expect(attrs.A.has("end")).toBe(true)
      expect(near(attrs.A.at(0), 0)).toBe(true)
      expect(near(attrs.A.at(4), 1)).toBe(true)
    end)

    test("a framed empty lane on a range row still draws", function()
      local obj = Instance.new("Part")
      framedLanes(obj, "attribute", "Life", { start = {} })

      local attrs = reader.resolve(module({ Life = knob(NumberRange.new(2, 3)):mod() }), ctxFor(obj))
      local drawn = attrs.Life.at(0)

      expect(typeof(drawn)).toBe("number")
      expect(drawn >= 2 and drawn <= 3).toBe(true)
    end)

    test("a default modifier whose endpoint equals the state rests", function()
      local attrs = reader.resolve(module({ A = knob(1):mod(mod.to(1)) }), ctxFor(Instance.new("Part")))

      expect(attrs.A.animated).toBe(false)
    end)

    test("a default modifier's own duration and delay are honored", function()
      local attrs =
        reader.resolve(module({ A = knob(0):mod(mod.from(5):duration(1):delay(1)) }), ctxFor(Instance.new("Part")))

      expect(attrs.A.duration).toBe(2)
      expect(near(attrs.A.at(0), 5)).toBe(true)
      expect(near(attrs.A.at(1), 5)).toBe(true)
      expect(near(attrs.A.at(2), 0)).toBe(true)
    end)

    test("a duration row stored as zero snaps the phase the module's clock would ramp", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("ADuration", 0)

      local m = module(
        {
          A = knob(0):mod(mod.to(1):duration(function(_, attrs)
            return attrs.ADuration
          end)),
          ADuration = knob(0.5),
        },
        nil,
        function()
          return 2
        end
      )

      local attrs = reader.resolve(m, ctxFor(obj))
      local ramped = reader.resolve(m, ctxFor(Instance.new("Part")))

      expect(near(attrs.A.at(0), 1)).toBe(true)
      expect(near(attrs.A.at(attrs.A.duration), 1)).toBe(true)
      expect(near(ramped.A.at(0), 0)).toBe(true)
    end)

    test("a range row draws a number per resolution and keeps the range as its value", function()
      local attrs = reader.resolve(module({ Life = knob(NumberRange.new(2, 3)):mod() }), ctxFor(Instance.new("Part")))

      local first = attrs.Life.at(0)
      local again = attrs.Life().at(0)

      expect(typeof(first)).toBe("number")
      expect(first >= 2 and first <= 3).toBe(true)
      expect(typeof(again)).toBe("number")
      expect(attrs.Life.value.Min).toBe(2)
    end)

    test("an empty lane on a range row still draws", function()
      local obj = Instance.new("Part")
      framed(obj, "attribute", "Life", {})

      local attrs = reader.resolve(module({ Life = knob(NumberRange.new(2, 3)):mod() }), ctxFor(obj))
      local drawn = attrs.Life.at(0)

      expect(typeof(drawn)).toBe("number")
      expect(drawn >= 2 and drawn <= 3).toBe(true)
    end)

    test("calling a track for a piece re-resolves it from the value given", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("A_Start", 0)
      obj:SetAttribute("A_End", 1)

      local attrs = reader.resolve(module({ A = knob(0):mod(mod.to(1)) }), ctxFor(obj))
      local piece = attrs.A(0.5)

      expect(near(piece.at(0), 0.5)).toBe(true)
      expect(near(piece.at(piece.duration), 1)).toBe(true)
      expect(piece.value).toBe(0.5)

      local plain = reader.resolve(module({ B = knob(0):mod(mod.to(1)) }), ctxFor(Instance.new("Part")))
      local fromHalf = plain.B(0.5)

      expect(near(fromHalf.at(0), 0.5)).toBe(true)
      expect(near(fromHalf.at(fromHalf.duration), 1)).toBe(true)
    end)

    test("a framed queue is taken at its word when a piece calls it", function()
      local obj = Instance.new("Part")
      framed(obj, "attribute", "A", { tween(0.2, 1, 1) })

      local attrs = reader.resolve(module({ A = knob(0):mod() }), ctxFor(obj))

      expect(near(attrs.A(0.5).at(0), 0.2)).toBe(true)
    end)

    test("a rule reading a mod row gets its track", function()
      local m = module({
        A = knob(2):mod(),
        B = knob(function(_, attrs)
          return attrs.A.at(0) + 1
        end),
      })

      expect(reader.resolve(m, ctxFor(Instance.new("Part"))).B).toBe(3)
    end)

    test("apply hands the track and the scope to the driver", function()
      local seen = {}
      local bind = reader.bind

      reader.bind = function(scope, track, write)
        seen.scope, seen.track, seen.write = scope, track, write
      end

      local ctx = ctxFor(Instance.new("Part"))
      ctx.scope = {}

      local ok, err = pcall(function()
        local attrs = reader.resolve(module({ A = knob(2):mod() }), ctx)
        local function write() end

        attrs.A:apply(write)

        expect(seen.scope).toBe(ctx.scope)
        expect(seen.track.at(0)).toBe(2)
        expect(seen.write).toBe(write)
      end)

      -- put back what the dispatcher bound at load, which every later
      -- spec's apply goes through
      reader.bind = bind

      if not ok then
        error(err, 0)
      end
    end)

    test("apply before a driver is bound errors", function()
      local bind = reader.bind
      local ctx = ctxFor(Instance.new("Part"))
      ctx.scope = {}

      local attrs = reader.resolve(module({ A = knob(2):mod() }), ctx)

      reader.bind = nil

      local ok = pcall(function()
        attrs.A:apply(noop)
      end)

      reader.bind = bind

      expect(ok).toBe(false)
    end)

    test("a vector row accepts the engine's other vector spelling", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("V", Vector3.new(1, 2, 3))

      local attrs = reader.resolve(module({ V = knob(vector.create(0, 0, 0)):mod() }), ctxFor(obj))

      expect(attrs.V.animated).toBe(false)
      expect(attrs.V.at(0).X).toBe(1)
    end)

    test("a row called with a span builds this piece's track over it", function()
      local obj = Instance.new("Part")

      local m = module(
        {
          Width = knob(0.2):mod(mod.from(2)),
        },
        nil,
        function()
          return 4
        end
      )

      local attrs = reader.resolve(m, ctxFor(obj))

      expect(attrs.Width.duration).toBe(4)
      expect(attrs.Width(nil, 1).duration).toBe(1)
      expect(near(attrs.Width(nil, 1).at(0), 2)).toBe(true)
      expect(near(attrs.Width(nil, 1).at(1), 0.2)).toBe(true)
      expect(attrs.Width(0.5, 2).duration).toBe(2)
      expect(near(attrs.Width(0.5, 2).at(0), 2)).toBe(true)
    end)

    test("a read finds its queues in the map it already holds", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("Old_Start", 0)
      obj:SetAttribute("Old_End", 1)

      local m = module({}, { Transparency = knob(1):mod():aliases("Old") })

      local calls = 0
      local original = attr.get

      local ok, err = pcall(function()
        attr.get = function(...)
          calls += 1
          return original(...)
        end

        local _, props = reader.resolve(m, ctxFor(obj))

        expect(calls).toBe(0)
        expect(props.Transparency.animated).toBe(true)
      end)

      attr.get = original

      if not ok then
        error(err, 0)
      end
    end)

    test("a row's queue is looked for once per read, however many spellings it has", function()
      local obj = Instance.new("Part")

      local child = Instance.new("RayValue")
      child.Name = "Old"
      child:SetAttribute("_START_VALUE", 0)
      child:SetAttribute("_END_VALUE", 1)
      child:SetAttribute("Duration", 2)
      child.Parent = obj

      local m = module({}, { Transparency = knob(1):mod():aliases("Old") })

      local probes = 0
      local original = attr.get

      local ok, err = pcall(function()
        attr.get = function(inst, key, ...)
          if inst == child and key == "_START_VALUE" then
            probes += 1
          end

          return original(inst, key, ...)
        end

        local _, props = reader.resolve(m, ctxFor(obj))

        -- the row is looked for on its own side and the attribute side old
        -- content authored on, under its name and under its alias; the child
        -- behind it is read once for all four
        expect(probes).toBe(1)
        expect(props.Transparency.animated).toBe(true)

        props.Transparency(nil, 2)
        props.Transparency(0.5)

        expect(probes).toBe(1)
      end)

      attr.get = original

      if not ok then
        error(err, 0)
      end
    end)

    test("a piece's call reads nothing the read did not", function()
      local obj = Instance.new("Part")
      obj:SetAttribute("Old_Start", 0)
      obj:SetAttribute("Old_End", 1)

      local m = module({}, { Transparency = knob(1):mod():aliases("Old") })

      local calls = 0
      local original = attr.get

      local ok, err = pcall(function()
        attr.get = function(...)
          calls += 1
          return original(...)
        end

        local _, props = reader.resolve(m, ctxFor(obj))
        local afterRead = calls

        local track
        for _ = 1, 3 do
          track = props.Transparency(nil, 2)
        end

        expect(calls).toBe(afterRead)
        expect(track.duration).toBe(2)
        expect(near(track.at(0), 0)).toBe(true)
        expect(near(track.at(2), 1)).toBe(true)
      end)

      attr.get = original

      if not ok then
        error(err, 0)
      end
    end)

    test("a read makes one piece for its rows and hands it back on the ctx", function()
      local ctx = ctxFor(Instance.new("Part"))
      local m = module({ A = knob(0):mod(), B = knob(0):mod() })
      m.events = { "dissipate" }

      local attrs = reader.resolve(m, ctx)

      expect(ctx.piece ~= nil).toBe(true)
      expect(ctx.piece.events[1]).toBe("dissipate")
      expect(attrs.A.has("dissipate")).toBe(false)
      expect(attrs.B.has("dissipate")).toBe(false)
    end)

    -- a piece of a module that declares no event can never fire, so one serves
    -- every read and a read allocates none
    test("reads of a module that fires no event share one still piece", function()
      local m = module({ A = knob(0):mod() })
      local first = ctxFor(Instance.new("Part"))
      local second = ctxFor(Instance.new("Part"))

      reader.resolve(m, first)
      reader.resolve(m, second)

      expect(first.piece ~= nil).toBe(true)
      expect(rawequal(first.piece, second.piece)).toBe(true)

      expect(function()
        first.piece:fire("dissipate", 0)
      end).toThrow()

      expect(next(first.piece.fired)).toBe(nil)
    end)

    test(
      "every piece call of a range row draws inside it, past a lane that moves nothing and beside one that does",
      function()
        local dropping = Instance.new("Part")
        local whole = Instance.new("Part")

        framedLanes(dropping, "attribute", "Life", { start = {} })
        framedLanes(whole, "attribute", "Life", { ["end"] = { tween(1, 4, 1) } })

        local m = module({ Life = knob(NumberRange.new(2, 3)):mod() })

        for _, obj in { dropping, whole } do
          local attrs = reader.resolve(m, ctxFor(obj))

          for _ = 1, 3 do
            local drawn = attrs.Life(nil, 3).at(0)

            expect(typeof(drawn)).toBe("number")
            expect(drawn >= 2 and drawn <= 3).toBe(true)
          end
        end

        expect(reader.resolve(m, ctxFor(whole)).Life(nil, 3).has("end")).toBe(true)
      end
    )

    test("an event lane runs on the piece the call form was handed", function()
      local obj = Instance.new("Part")

      framedLanes(obj, "attribute", "A", {
        start = { tween(0, 1, 4) },
        dissipate = { { kind = "tween", chain = true, duration = 1, finish = value.lit(0) } },
      })

      local m = module({ A = knob(0):mod() })
      m.events = { "dissipate" }

      local attrs = reader.resolve(m, ctxFor(obj))
      local piece = mods.piece(m.events)
      local track = attrs.A(nil, 4, piece)

      expect(track.has("dissipate")).toBe(true)

      piece:fire("dissipate", 2)

      expect(near(track.at(2.5), 0.25)).toBe(true)
    end)

    test("a row's track answers each lane's reach", function()
      local obj = Instance.new("Part")

      framedLanes(obj, "attribute", "A", {
        start = { tween(0, 1, 2) },
        dissipate = { { kind = "tween", chain = true, duration = 0.4, finish = value.lit(1) } },
      })

      local m = module({ A = knob(0):mod() })
      m.events = { "dissipate" }

      local attrs = reader.resolve(m, ctxFor(obj))
      local track = attrs.A(nil, 4, mods.piece(m.events))
      local resting = reader.resolve(module({ B = knob(3):mod() }), ctxFor(Instance.new("Part"))).B

      expect(track.reach("start")).toBe(2)
      expect(near(track.reach("dissipate"), 0.4)).toBe(true)
      expect(track.reach("end")).toBe(0)
      expect(resting.reach("start")).toBe(0)
    end)

    -- an authored map that silences the default lead rests the row at its own
    -- value rather than where a lead that no longer runs began
    test("a row whose authored lane waits rests at its own value", function()
      local obj = Instance.new("Part")

      framedLanes(obj, "attribute", "A", {
        start = {},
        ["end"] = { { kind = "tween", chain = true, duration = 1, finish = value.lit(1) } },
      })

      local m = module({ A = knob(0):mod(mod.from(0.9):duration(1)) }, nil, function()
        return 4
      end)

      local track = reader.resolve(m, ctxFor(obj)).A

      expect(track.value).toBe(0)
      expect(track.at(0)).toBe(track.value)
      expect(near(track.at(3), 0)).toBe(true)
      expect(near(track.at(4), 1)).toBe(true)
    end)

    -- a default made of lanes may have nothing on the row's own lane, and the
    -- row still rests where its value says it does until an event fires
    test("a default modifier waiting on an event rests at the row's value", function()
      local m = module({ A = knob(0):mod(mod.to(1):lane("dissipate")) })
      m.events = { "dissipate" }

      local attrs = reader.resolve(m, ctxFor(Instance.new("Part")))
      local piece = mods.piece(m.events)
      local track = attrs.A(nil, 4, piece)

      expect(track.has("dissipate")).toBe(true)
      expect(near(track.at(0), 0)).toBe(true)
      expect(near(track.at(3), 0)).toBe(true)

      piece:fire("dissipate", 1)

      expect(near(track.at(1), 0)).toBe(true)
      expect(track.at(3) > 0).toBe(true)
      expect(near(track.at(5), 1)).toBe(true)
    end)

    -- the instance holds the range itself, where the row's lanes sample numbers:
    -- a lane chaining from where the row stands used to read the range off the
    -- instance as it was built and throw, which ended the whole emit
    test("a lane chaining on a range row whose range is stored runs from a number inside it", function()
      for _, lane in { "start", "end" } do
        for _, finish in { NumberRange.new(0, 0), 0 } do
          local obj = Instance.new("Part")

          obj:SetAttribute("Speed", NumberRange.new(5, 6))
          framedLanes(obj, "attribute", "Speed", {
            [lane] = { { kind = "tween", chain = true, duration = 1, finish = value.lit(finish) } },
          })

          local m = module({ Speed = knob(NumberRange.new(5, 5)):mod() }, nil, function()
            return 4
          end)

          local track = reader.resolve(m, ctxFor(obj)).Speed
          local from = if lane == "end" then 3 else 0
          local drawn = track.at(from)

          expect(typeof(drawn)).toBe("number")
          expect(drawn >= 5 and drawn <= 6).toBe(true)
          expect(near(track.at(from + 0.5), drawn / 2)).toBe(true)
          expect(near(track.at(from + 1), 0)).toBe(true)
        end
      end
    end)
  end)
end)
