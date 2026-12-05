const format = require("@mod/sequence/format")
const harness = require("@tests/harness")
const describe, test, expect = harness.describe, harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

const function row(parent: Instance, class: string, name: string, attrs: { [string]: any }): Instance
  const inst = harness.make(class, parent)

  inst.Name = name

  for field, value in attrs do
    inst:SetAttribute(field, value)
  end

  return inst
end

const function key(parent: Instance, frame: number, x: number, attrs: { [string]: any }?)
  const value = row(parent, "CFrameValue", tostring(frame), attrs or {}) :: any

  value.Value = CFrame.new(x, 0, 0)
end

const function build(attrs: { [string]: any }): Folder
  const sequence = row(nil :: any, "Folder", "Seq", { version = 1, fps = 30, length = 90, runtime = "3.3.0" })

  for field, value in attrs do
    sequence:SetAttribute(field, value)
  end

  const rig = row(sequence, "Folder", "Rig", {
    kind = "rig",
    order = 1,
    tag = "VFXForgeItem_rig",
    animation = "Walk",
    start = 12,
    rest = CFrame.new(0, 5, 0),
  })

  key(rig, 40, 4, { style = "Quad", direction = "In" })
  key(rig, 0, 1)
  row(sequence, "Folder", "World", { kind = "world", order = 2 })
  row(sequence, "Folder", "ForgeAnimSaves", {})

  row(rig, "Folder", "Slash", {
    kind = "clip",
    order = 1,
    tag = "VFXForgeItem_a",
    frame = 5,
    offset = CFrame.new(1, 2, 3),
    mode = "hold",
    ending = 40,
  })
  row(rig, "Folder", "Shake", { kind = "event", order = 2, frame = 30, key = "e1" })

  const part = row(rig, "Folder", "Door", { kind = "part", order = 3, tag = "VFXForgeItem_p" })

  key(part, 20, 3)
  key(part, 0, 1)
  key(part, 10, 2)

  return sequence :: any
end

harness.suite(function()
  describe("sequence format", function()
    test("reads every row kind", function()
      const data = format.read(build({})) :: any

      expect(data.name).toBe("Seq")
      expect(data.fps).toBe(30)
      expect(data.length).toBe(90)
      expect(data.runtime).toBe("3.3.0")
      expect(#data.needs).toBe(0)
      expect(#data.groups).toBe(2)

      const rig, world = data.groups[1], data.groups[2]

      expect(rig.kind).toBe("rig")
      expect(rig.tag).toBe("VFXForgeItem_rig")
      expect(rig.animation).toBe("Walk")
      expect(rig.start).toBe(12)
      expect(rig.rest).toBe(CFrame.new(0, 5, 0))
      expect(#rig.keys).toBe(2)
      expect(rig.keys[1].frame).toBe(0)
      expect(rig.keys[1].style).toBe("Linear")
      expect(rig.keys[1].direction).toBe("Out")
      expect(rig.keys[2].style).toBe("Quad")
      expect(rig.keys[2].direction).toBe("In")
      expect(world.kind).toBe("world")
      expect(world.rest).toBe(nil)

      const clip, event, part = rig.items[1], rig.items[2], rig.items[3]

      expect(clip.kind).toBe("clip")
      expect(clip.frame).toBe(5)
      expect(clip.attach).toBe("follow")
      expect(clip.offset).toBe(CFrame.new(1, 2, 3))
      expect(clip.mode).toBe("hold")
      expect(clip.ending).toBe(40)
      expect(event.kind).toBe("event")
      expect(event.frame).toBe(30)
      expect(event.key).toBe("e1")
      expect(part.kind).toBe("part")
      expect(part.tag).toBe("VFXForgeItem_p")
      expect(#part.keys).toBe(3)
      expect(part.keys[1].frame).toBe(0)
      expect(part.keys[2].frame).toBe(10)
      expect(part.keys[3].frame).toBe(20)
    end)

    test("refuses a newer version", function()
      const data, refusal = format.read(build({ version = 2 }))

      expect(data).toBe(nil)
      expect((refusal :: any).why).toBe("newer")
      expect((refusal :: any).version).toBe(2)
      expect((refusal :: any).runtime).toBe("3.3.0")
    end)

    test("refuses a folder with no version", function()
      const data, refusal = format.read(build({ version = "1" }))

      expect(data).toBe(nil)
      expect((refusal :: any).why).toBe("unversioned")
    end)

    test("refuses a need it does not know, by name", function()
      const data, refusal = format.read(build({ needs = "camera" }))

      expect(data).toBe(nil)
      expect((refusal :: any).why).toBe("needs")
      expect((refusal :: any).need).toBe("camera")
    end)

    test("a needs attribute that is not a string refuses as malformed", function()
      const data, refusal = format.read(build({ needs = 5 }))

      expect(data).toBe(nil)
      expect((refusal :: any).why).toBe("needs")
      expect((refusal :: any).need).toBe("<malformed>")
    end)

    test("several needs with one unknown refuse naming the unknown one", function()
      format.KNOWN.camera = true

      const data, refusal = format.read(build({ needs = "camera sound" }))

      format.KNOWN.camera = nil

      expect(data).toBe(nil)
      expect((refusal :: any).need).toBe("sound")
    end)

    test("a clip with no mode reads as emit", function()
      const sequence = build({})

      row(sequence.Rig, "Folder", "Plain", { kind = "clip", order = 9 })

      const data = format.read(sequence) :: any
      const clip = data.groups[1].items[4]

      expect(clip.mode).toBe("emit")
      expect(clip.attach).toBe("follow")
    end)

    test("a known need reads", function()
      format.KNOWN.camera = true

      const data, refusal = format.read(build({ needs = "camera" }))

      format.KNOWN.camera = nil

      expect(refusal).toBe(nil)
      expect((data :: any).needs[1]).toBe("camera")
    end)

    test("an unknown row kind reads as unknown and the rest still reads", function()
      const sequence = build({})

      row(sequence, "Folder", "Odd", { kind = "hologram", order = 0 })
      row(sequence.Rig, "Folder", "Mystery", { kind = "swirl", order = 0 })

      const data = format.read(sequence) :: any

      expect(#data.groups).toBe(3)
      expect(data.groups[1].kind).toBe("unknown")
      expect(data.groups[2].kind).toBe("rig")
      expect(data.groups[2].items[1].kind).toBe("unknown")
      expect(data.groups[2].items[2].kind).toBe("clip")
    end)

    test("a rig group's animation_id reads as a number from a number or an rbxassetid string, else nil", function()
      const function idOf(value: any): number?
        const sequence = build({})

        sequence.Rig:SetAttribute("animation_id", value)

        return (format.read(sequence) :: any).groups[1].animationId
      end

      expect(idOf(123)).toBe(123)
      expect(idOf("rbxassetid://456")).toBe(456)
      expect(idOf("789")).toBe(789)
      expect(idOf("abc")).toBe(nil)
      expect(idOf(0)).toBe(nil)
      expect(idOf(-1)).toBe(nil)
      expect(idOf(nil)).toBe(nil)

      const sequence = build({})

      sequence.World:SetAttribute("animation_id", 123)

      expect((format.read(sequence) :: any).groups[2].animationId).toBe(nil)
    end)
  end)
end)
