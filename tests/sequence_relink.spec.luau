const harness = require("@tests/harness")
const scheduler = require("@mod/scheduler")
const player = require("@mod/sequence/player")

const describe, test, expect = harness.describe, harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

const function named(class: string, name: string, parent: Instance?): Instance
  const inst = harness.make(class, parent)

  inst.Name = name

  return inst
end

const function row(parent: Instance, class: string, name: string, attrs: { [string]: any }): Instance
  const inst = named(class, name, parent)

  for field, value in attrs do
    inst:SetAttribute(field, value)
  end

  return inst
end

-- a rig with a hand on each side, each holding an attachment
const function rigOf(name: string, hands: { string }): Model
  const model = named("Model", name) :: Model

  for _, hand in hands do
    named("Attachment", "Grip", named("Part", hand, model))
  end

  return model
end

const function gripOf(model: Instance, hand: string): Instance?
  const part = model:FindFirstChild(hand)

  return if part then part:FindFirstChild("Grip") else nil
end

-- an export as the sequencer writes it: a held Beam at frame 2 between the
-- rig copy's two grips, inside a stand-in of the hand it follows
const function exported(): (Instance, Instance)
  const root = named("Folder", "Export")
  const sequence = row(root, "Folder", "Seq", { version = 1, fps = 60, length = 30 })
  const group =
    row(sequence, "Folder", "Hero", { kind = "rig", order = 1, tag = "VFXForgeItem_rig", rest = CFrame.new() })

  row(group, "Folder", "Arc", { kind = "clip", order = 1, frame = 2, tag = "VFXForgeItem_arc", mode = "hold" })

  const rigCopy = rigOf("Hero", { "LeftHand", "RightHand" })

  rigCopy.Parent = named("Folder", "Rigs", root)
  rigCopy:AddTag("VFXForgeItem_rig")

  const holder = named("Part", "LeftHand", named("Model", "Hero", named("Folder", "Effects", root)))
  const beam = named("Beam", "Arc", holder) :: Beam

  beam:AddTag("VFXForgeItem_arc")
  beam.Attachment0 = gripOf(rigCopy, "LeftHand") :: Attachment
  beam.Attachment1 = gripOf(rigCopy, "RightHand") :: Attachment

  return root, rigCopy
end

-- the copy the play put out of the Beam on `model`, and the play, to clear
-- once the copy is read
const function played(model: Model): (Beam, player.Handle)
  local copy: Beam? = nil

  const host = {
    setup = true,
    emit = function() end,
    enable = function(inst: Instance)
      copy = inst :: Beam
    end,
    disable = function() end,
  }

  const handle = player.new((exported()), host):Play({ origin = CFrame.new(), rigs = { Hero = { model = model } } })

  scheduler.start()

  for _ = 1, 10 do
    harness.render(1 / 60)
  end

  scheduler.stop()

  return copy :: Beam, handle
end

harness.suite(function()
  describe("a followed clip's references", function()
    test("point at the mapped model's instances where they pointed into the rig copy", function()
      const model = rigOf("Character", { "LeftHand", "RightHand" })
      const copy, handle = played(model)

      expect(copy.Parent).toBe(model:FindFirstChild("LeftHand"))
      expect(copy.Attachment0).toBe(gripOf(model, "LeftHand"))
      expect(copy.Attachment1).toBe(gripOf(model, "RightHand"))
      handle:Clear()
    end)

    test("stay in the export where the model lacks the path, and warn once naming it", function()
      const model = rigOf("Character", { "LeftHand" })
      local copy: Beam
      local handle: player.Handle

      const warnings = harness.captureWarnings(function()
        copy, handle = played(model)
      end)

      expect(copy.Attachment0).toBe(gripOf(model, "LeftHand"))
      expect((copy.Attachment1 :: Attachment).Parent.Parent.Parent.Name).toBe("Rigs")
      expect(#warnings).toBe(1)
      expect(string.find(warnings[1], "Attachment1 points at RightHand.Grip", 1, true) ~= nil).toBe(true)
      handle:Clear()
    end)
  end)
end)
