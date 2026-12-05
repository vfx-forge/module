const harness = require("@tests/harness")
const scheduler = require("@mod/scheduler")
const player = require("@mod/sequence/player")

const describe, test, expect = harness.describe, harness.test, harness.expect
const CFrame = harness.datatypes.CFrame

-- where each grip sits on its hand in the export's rig copy
const GRIP = CFrame.new(0, -1, 0.25)
const TIP = CFrame.new(0, -1.5, 0)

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
-- rig copy's two grips, inside a stand-in of the hand it follows, or on the
-- rig copy's left grip itself when it sat in the rig in Studio
const function exported(inRig: boolean): (Instance, Instance)
  const root = named("Folder", "Export")
  const sequence = row(root, "Folder", "Seq", { version = 1, fps = 60, length = 30 })
  const group =
    row(sequence, "Folder", "Hero", { kind = "rig", order = 1, tag = "VFXForgeItem_rig", rest = CFrame.new() })

  row(group, "Folder", "Arc", { kind = "clip", order = 1, frame = 2, tag = "VFXForgeItem_arc", mode = "hold" })

  const rigCopy = rigOf("Hero", { "LeftHand", "RightHand" })

  for _, hand in { "LeftHand", "RightHand" } do
    (gripOf(rigCopy, hand) :: Attachment).CFrame = GRIP
  end

  rigCopy.Parent = named("Folder", "Rigs", root)
  rigCopy:AddTag("VFXForgeItem_rig")

  const holder = if inRig
    then gripOf(rigCopy, "LeftHand") :: Instance
    else named("Part", "LeftHand", named("Model", "Hero", named("Folder", "Effects", root)))
  const beam = named("Beam", "Arc", holder) :: Beam

  beam:AddTag("VFXForgeItem_arc")
  beam.Attachment0 = gripOf(rigCopy, "LeftHand") :: Attachment
  beam.Attachment1 = gripOf(rigCopy, "RightHand") :: Attachment

  return root, rigCopy
end

-- the copy the play put out of the Beam on `model`, and the play, to clear
-- once the copy is read
const function played(model: Model, inRig: boolean?): (Beam, player.Handle)
  local copy: Beam? = nil

  const host = {
    setup = true,
    emit = function() end,
    enable = function(inst: Instance)
      copy = inst :: Beam
    end,
    disable = function() end,
  }

  const handle =
    player.new((exported(inRig == true)), host):Play({ origin = CFrame.new(), rigs = { Hero = { model = model } } })

  scheduler.start()

  for _ = 1, 10 do
    harness.render(1 / 60)
  end

  scheduler.stop()

  return copy :: Beam, handle
end

-- an export as the sequencer writes it now, with no rig copy: a held Beam
-- at frame 2 on a stand-in of Attacker's left grip under Effects, its other
-- end on a stand-in of the right hand's tip there. unmarked, the holder
-- stands in for some other model named Attacker
const function heldOutside(marked: boolean): (Instance, Attachment)
  const root = named("Folder", "Export")
  const sequence = row(root, "Folder", "Seq", { version = 1, fps = 60, length = 30 })
  const group =
    row(sequence, "Folder", "Attacker", { kind = "rig", order = 1, tag = "VFXForgeItem_rig", rest = CFrame.new() })

  row(group, "Folder", "Arc", { kind = "clip", order = 1, frame = 2, tag = "VFXForgeItem_arc", mode = "hold" })

  const holder = named("Model", "Attacker", named("Folder", "Effects", root))

  if marked then
    holder:SetAttribute("VFXForgeRig", true)
  end
  const grip = named("Attachment", "Grip", named("Part", "LeftHand", holder)) :: Attachment
  const tip = named("Attachment", "Tip", named("Part", "RightHand", holder)) :: Attachment
  const beam = named("Beam", "Arc", grip) :: Beam

  grip.CFrame = GRIP
  tip.CFrame = TIP
  beam:AddTag("VFXForgeItem_arc")
  beam.Attachment0 = grip
  beam.Attachment1 = tip

  return root, tip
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

    test("add the attachments the model lacks under its parts for the play, and take them out after", function()
      const model = named("Model", "Character") :: Model

      named("Part", "LeftHand", model)
      named("Part", "RightHand", model)

      const constructor = Instance

      -- selene: allow(unscoped_variables, incorrect_standard_library_use)
      Instance = harness.datatypes.Instance

      const ok, err = pcall(function()
        const copy, handle = played(model, true)
        const left, right = gripOf(model, "LeftHand"), gripOf(model, "RightHand")

        expect(left ~= nil and right ~= nil).toBe(true)
        expect((left :: Attachment).CFrame).toBe(GRIP)
        expect((right :: Attachment).CFrame).toBe(GRIP)
        expect(copy.Parent).toBe(left)
        expect(copy.Attachment0).toBe(left)
        expect(copy.Attachment1).toBe(right)

        -- a second play on the same model uses the same ones and keeps them
        -- until it is over too
        const again, other = played(model, true)
        local grips = 0

        for _, child in (model:FindFirstChild("LeftHand") :: Instance):GetChildren() do
          if child.Name == "Grip" then
            grips += 1
          end
        end

        expect(grips).toBe(1)
        expect(again.Parent).toBe(left)
        expect(again.Attachment0).toBe(left)

        handle:Clear()

        expect(gripOf(model, "LeftHand")).toBe(left)
        expect(gripOf(model, "RightHand")).toBe(right)

        other:Clear()

        expect(gripOf(model, "LeftHand")).toBe(nil)
        expect(gripOf(model, "RightHand")).toBe(nil)
      end)

      -- selene: allow(unscoped_variables, incorrect_standard_library_use)
      Instance = constructor

      if not ok then
        error(err, 0)
      end
    end)

    test("point into the mapped model where they pointed at a stand-in of the rig under Effects", function()
      const constructor = Instance

      -- selene: allow(unscoped_variables, incorrect_standard_library_use)
      Instance = harness.datatypes.Instance

      const ok, err = pcall(function()
        for _, hasTip in { true, false } do
          const model = rigOf("Character", { "LeftHand" })
          const hand = named("Part", "RightHand", model)
          const existing = if hasTip then named("Attachment", "Tip", hand) else nil
          local copy: Beam? = nil

          const host = {
            setup = true,
            emit = function() end,
            enable = function(inst: Instance)
              copy = inst :: Beam
            end,
            disable = function() end,
          }

          const handle = player.new((heldOutside(true)), host):Play({
            origin = CFrame.new(),
            rigs = { Attacker = { model = model } },
          })

          scheduler.start()

          for _ = 1, 10 do
            harness.render(1 / 60)
          end

          scheduler.stop()

          const tip = hand:FindFirstChild("Tip") :: Attachment

          expect((copy :: Beam).Parent).toBe(gripOf(model, "LeftHand"))
          expect((copy :: Beam).Attachment0).toBe(gripOf(model, "LeftHand"))
          expect((copy :: Beam).Attachment1).toBe(tip)

          if existing then
            expect(tip).toBe(existing)
          else
            expect(tip.CFrame).toBe(TIP)
          end

          handle:Clear()

          expect(hand:FindFirstChild("Tip")).toBe(existing)
        end
      end)

      -- selene: allow(unscoped_variables, incorrect_standard_library_use)
      Instance = constructor

      if not ok then
        error(err, 0)
      end
    end)

    test("leave a stand-in under Effects named like a rig but not marked as its holder", function()
      const constructor = Instance

      -- selene: allow(unscoped_variables, incorrect_standard_library_use)
      Instance = harness.datatypes.Instance

      const ok, err = pcall(function()
        const model = rigOf("Character", { "LeftHand" })
        const hand = named("Part", "RightHand", model)
        const root, tip = heldOutside(false)
        local copy: Beam? = nil

        const host = {
          setup = true,
          emit = function() end,
          enable = function(inst: Instance)
            copy = inst :: Beam
          end,
          disable = function() end,
        }

        const handle = player.new(root, host):Play({ origin = CFrame.new(), rigs = { Attacker = { model = model } } })

        scheduler.start()

        for _ = 1, 10 do
          harness.render(1 / 60)
        end

        scheduler.stop()

        expect((copy :: Beam).Attachment1).toBe(tip)
        expect(hand:FindFirstChild("Tip")).toBe(nil)
        handle:Clear()
      end)

      -- selene: allow(unscoped_variables, incorrect_standard_library_use)
      Instance = constructor

      if not ok then
        error(err, 0)
      end
    end)

    test("an export with no Rigs warns only when a row of a rig that has no stand-in is missing", function()
      const host = { setup = true, emit = function() end, enable = function() end, disable = function() end }

      const function warned(root: Instance, rig: string): { string }
        const model = rigOf("Character", { "LeftHand", "RightHand" })

        return harness.captureWarnings(function()
          player.new(root, host):Play({ origin = CFrame.new(), rigs = { [rig] = { model = model } } }):Clear()
        end)
      end

      -- the followed effects stand in Effects: nothing is skipped
      expect(#warned((heldOutside(true)), "Attacker")).toBe(0)

      -- an older export kept them in the rig's copy, deleted with Rigs
      const root, rigCopy = exported(true)
      const rigs = rigCopy.Parent :: Instance

      rigs:Destroy()

      const warnings = warned(root, "Hero")

      expect(#warnings).toBe(2)
      expect(string.find(warnings[1], "Hero.Arc is not in the export", 1, true) ~= nil).toBe(true)
      expect(string.find(warnings[2], "rig Hero has no copy in Rigs and no stand-in under Effects", 1, true) ~= nil).toBe(
        true
      )
    end)
  end)
end)
