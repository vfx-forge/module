--!nolint LocalShadow
local curve = require("@mod/curve")
local tween = require("@mod/tween")
local reader = require("@mod/reader")
local utility = require("@mod/utility")
local adapters = require("@mod/adapters")
local lifetime = require("@mod/lifetime")
const standing = require("@mod/standing")
const flipbook_rows = require("@mod/common/flipbook_rows")

local pool = require("@srv/pool")
local containers = require("@srv/containers")
const enabled_effects = require("@srv/enabled_effects")

-- the constant beams up: the first tick of a loop or window puts one up, and
-- the ticks after it leave it be until a row is edited
const Standing = standing.book(enabled_effects.ticking)

-- a transparency under a TransparencyScale: below 1 toward opaque, above it
-- toward clear, by how far the scale is from 1
const function scaleTransparency(value: number, tscale: number): number
  const offset = if tscale > 1 then tscale - 1 else 1 - tscale
  const base = if tscale > 1 then 1 - value else -value

  return value + base * offset
end

const function scaledSequence(seq: NumberSequence, tscale: number): NumberSequence
  const keypoints = table.create(#seq.Keypoints)

  for i, kp in seq.Keypoints do
    keypoints[i] = NumberSequenceKeypoint.new(kp.Time, scaleTransparency(kp.Value, tscale), kp.Envelope)
  end

  return NumberSequence.new(keypoints)
end

-- an offset with its position grown `by` about its parent's origin, as
-- Model:ScaleTo grows an attachment's
const function grownBy(cf: CFrame, by: number): CFrame
  return if by == 1 then cf else CFrame.new(cf.Position * by) * (cf - cf.Position)
end

-- the scale a model's lanes were authored at, `now` being what it reads: its
-- scale at rest, which a spin scaling it or a model above it may have left
-- before the beam was read
const function restingScale(model: Model, now: number): number
  local scale = now
  local at: Instance? = model

  while at ~= nil do
    const rest = if at:IsA("Model") then lifetime.restOf(at) else nil

    if rest ~= nil then
      scale *= rest / (at :: Model):GetScale()
    end

    at = at.Parent
  end

  return scale
end

-- the attachments each end of a stretched beam sits in, innermost first, and
-- its own offset in the innermost
type Nests = { chain0: { Attachment }, chain1: { Attachment }, offset0: CFrame, offset1: CFrame }

-- the clone every emit plays on, with throwaway attachments whenever the
-- length is not 1: getting this wrong is not cosmetic, since setLengthScale
-- below would move the real attachments and the scope's restore runs on the
-- clone. answers the attachments each authored end sits in when either end
-- is nested, which the throwaways then follow every frame
local function prepare(ctx: reader.Ctx, attrs: any): (Beam?, Nests?)
  local ref = ctx.ref :: Beam
  local scope = ctx.scope
  local att0, att1 = ref.Attachment0, ref.Attachment1

  if not att0 or not att1 then
    return nil
  end

  -- the copy keeps its children, which the beam emits as its nested effects
  local clone = pool.take(scope, ref) :: Beam
  local nests: Nests? = nil

  -- a constant beam's tag on the copy would start a loop of its own there,
  -- whose copies would start theirs
  clone:RemoveTag(utility.ENABLED_VFX_TAG)

  -- any length other than 1 moves attachments, and only throwaway ones may
  -- move, or an overlapping emit would read the scaled ones as authored
  local lengthScale = attrs.LengthScale

  if lengthScale.animated or lengthScale.at(0) ~= 1 then
    local a = pool.take(scope, att0, true) :: Attachment
    local b = pool.take(scope, att1, true) :: Attachment

    local host0, chain0 = utility.attachmentHost(att0)
    local host1, chain1 = utility.attachmentHost(att1)

    a.Name = "_ForgeTempAttachment"
    b.Name = "_ForgeTempAttachment"

    -- a pool copy is never saved, but one taken before the pool starts is
    -- Archivable as its source is
    a.Archivable = false
    b.Archivable = false

    a:AddTag(utility.EMIT_EXCLUDE_TAG)
    b:AddTag(utility.EMIT_EXCLUDE_TAG)

    clone.Attachment0 = a
    clone.Attachment1 = b

    if #chain0 > 0 then
      a.CFrame = utility.attachmentOffset(chain0, att0.CFrame)
    end

    if #chain1 > 0 then
      b.CFrame = utility.attachmentOffset(chain1, att1.CFrame)
    end

    a.Parent = host0
    b.Parent = host1

    if #chain0 > 0 or #chain1 > 0 then
      nests = { chain0 = chain0, chain1 = chain1, offset0 = att0.CFrame, offset1 = att1.CFrame }
    end
  end

  -- the reader has already run by here, so the clone is for what this effect
  -- reads of its own below and for the plans that will read from it. its
  -- queues are handed over once the EmitDelay is out (play.emit)
  ctx.obj = clone

  return clone, nests
end

-- where a finished beam's EmitOnFinish plays: a stand-in for the beam's own parent, which it played in before the
-- runtime kept its copies in the container, so an attachment there keeps its offset and an emitter its volume.
-- the parent is the author's, so nothing is parented into it
local function finishHost(scope: lifetime.effect, ref: Beam, obj: Beam): BasePart
  const host = lifetime.hold(scope, Instance.new("Part"))
  const parent = ref.Parent
  const a0, a1 = obj.Attachment0, obj.Attachment1

  host.Name = "EmitOnFinish"
  host.Archivable = false
  host.Anchored = true
  host.CanCollide = false
  host.CanQuery = false
  host.CanTouch = false
  host.CastShadow = false
  host.Transparency = 1

  if parent ~= nil and parent:IsA("BasePart") then
    host.Size = parent.Size
    host.CFrame = parent.CFrame
  elseif parent ~= nil and parent:IsA("Attachment") then
    host.Size = Vector3.zero
    host.CFrame = parent.WorldCFrame
  elseif a0 ~= nil and a1 ~= nil then
    host.Size = Vector3.zero
    host.CFrame = CFrame.new(a0.WorldPosition:Lerp(a1.WorldPosition, 0.5))
  end

  host.Parent = containers.of("beam")

  return host
end

-- the part of a constant beam's timeline that repeats: up to where the first
-- of its end lanes starts, the whole of it when none has one
const function cycleOf(bound: { { any } }, span: number): number
  local cycle = span

  for _, entry in bound do
    const track = entry[1]

    if track.has("end") then
      cycle = math.min(cycle, math.max(span - track.reach("end"), 0))
    end
  end

  return cycle
end

local play = {}

-- the runs up, which a spec reads
play.standing = Standing

function play.emit(ctx: reader.Ctx, attrs: any, props: any)
  const ref = ctx.ref :: Beam
  const scope = ctx.scope
  const duration = ctx.duration :: number

  const constant = ctx.constant == true
  const token = scope.emit

  -- an emit of an enabled beam switches it off; the tick's own emits leave
  -- it as it is. the api's emit of one its loop plays never gets here
  -- (enabled_effects.looping): this is a window's, a nested one's, or one no
  -- loop holds
  if attrs.Enabled and not constant then
    enabled_effects.switch(ref, false)
  end

  if constant then
    const up = standing.claim(Standing, token, ref)

    if up == nil then
      return
    end

    up.stop = function()
      lifetime.kill(scope)
    end

    lifetime.hold(scope, function()
      standing.down(Standing, up)
    end)
  end

  -- a Duration switches the beam on for that long, its ticks keeping one up
  if attrs.EmitDuration > 0 and not constant then
    lifetime.wait(scope, attrs.EmitDelay)
    enabled_effects.window(ctx, ctx.effect :: any, attrs.EmitDuration, attrs.Speed)

    return
  end

  local obj, nests = prepare(ctx, attrs)

  if obj == nil then
    return
  end

  local emitOnFinish = scope.effects.prepareEmitOnFinish(obj, scope)

  local width0 = props.Width0
  local width1 = props.Width1
  local curve0 = props.CurveSize0
  local curve1 = props.CurveSize1
  local texSpeed = props.TextureSpeed
  local texLength = props.TextureLength

  local speed = attrs.Speed
  local tScale = attrs.TransparencyScale
  local lengthScale = attrs.LengthScale

  -- the model whose scale the rows were read at, before any delay
  const model = ref:FindFirstAncestorOfClass("Model") :: Model?
  const scaledFrom = if model ~= nil then model:GetScale() else nil
  const restedAt = if model ~= nil then restingScale(model, scaledFrom :: number) else nil

  utility.delayFrom(scope, constant, attrs.EmitDelay)

  -- switched off while it waited
  if constant and not enabled_effects.ticking(token) then
    return
  end

  if ctx.copied then
    ctx.copied(obj, scope)
  end

  obj.Enabled = true

  local children = lifetime.join(scope)

  utility.speedFrom(scope, constant, speed)

  scope.effects.emitNested(obj, scope.depth + 1, scope, children, ref)

  -- what a constant run writes every frame from where its timeline stands,
  -- in place of a tween each
  const bound: { { any } } = {}

  const function bind(track: any, write: (v: any) -> ())
    if not constant or track.claimed or not track.animated then
      tween.drive(scope, track, write)
      return
    end

    write(track.at(0))
    table.insert(bound, { track, write })
  end

  local setTexSpeed, setTexOffset = adapters.beam(scope, obj, texSpeed.at(0), texSpeed.animated)

  if texSpeed.animated then
    bind(texSpeed, setTexSpeed)
  end

  local refTpKp = ref.Transparency.Keypoints

  local numKeypoints = #refTpKp
  local scaledKeypoints = table.create(numKeypoints)

  local keypointData = table.create(numKeypoints)

  for i, kp in refTpKp do
    keypointData[i] = {
      time = kp.Time,
      value = kp.Value,
      envelope = kp.Envelope,
    }
  end

  local lastTScale = nil

  local function setTScale(tscale: number)
    if lastTScale and math.abs(tscale - lastTScale) < 0.001 then
      return
    end

    lastTScale = tscale

    for i, kd in keypointData do
      scaledKeypoints[i] = NumberSequenceKeypoint.new(kd.time, scaleTransparency(kd.value, tscale), kd.envelope)
    end

    obj.Transparency = NumberSequence.new(scaledKeypoints)
  end

  local att0, att1 = obj.Attachment0, obj.Attachment1
  local stretch = lengthScale.at(0)

  -- how far the model the beam sits in has grown since `from`, where it
  -- carries both of the beam's authored ends; 1 anywhere else
  const carried = model ~= nil
    and ref.Attachment0 ~= nil
    and ref.Attachment1 ~= nil
    and ref.Attachment0:IsDescendantOf(model)
    and ref.Attachment1:IsDescendantOf(model)

  const function grownSince(from: number?): number
    return if carried and from ~= nil then (model :: Model):GetScale() / from else 1
  end

  -- the throwaways' offsets as read now, after the delay, and the scale the
  -- model had then: growth after this is applied on top of them, growth
  -- during the delay is in them already
  const read0, read1 = att0 and att0.CFrame, att1 and att1.CFrame
  const readAt = if model ~= nil then model:GetScale() else nil

  -- where the throwaways stand now in their parent: a nested end's offset
  -- in the attachment it was authored in, taken before the delay, carried
  -- through the attachments between as they stand and grown since then; any
  -- other end's as read, grown since
  const function based(): (CFrame?, CFrame?)
    if nests ~= nil then
      const by = grownSince(scaledFrom)

      return utility.attachmentOffset(nests.chain0, grownBy(nests.offset0, by)),
        utility.attachmentOffset(nests.chain1, grownBy(nests.offset1, by))
    end

    const by = grownSince(readAt)

    return read0 and grownBy(read0, by), read1 and grownBy(read1, by)
  end

  local cf0, cf1 = based()

  local function setLengthScale(scale: number)
    if not cf0 or not cf1 then
      return
    end

    stretch = scale

    -- calculate the original offset vector from att0 to att1
    local offset = cf1.Position - cf0.Position
    local halfOffset = offset * 0.5

    -- calculate center point
    local center = cf0.Position + halfOffset

    -- scale the half-offsets and apply from center
    local scaledHalfOffset = halfOffset * scale

    att0.CFrame = CFrame.new(center - scaledHalfOffset) * (cf0 - cf0.Position)
    att1.CFrame = CFrame.new(center + scaledHalfOffset) * (cf1 - cf1.Position)
  end

  -- every tween below counts the beam's own clock, which the speed row scales
  bind(tScale, setTScale)

  -- the Transparency row's own modifiers. a beam with a modifier on
  -- TransparencyScale plays that one instead, as it always did: the two would
  -- write the same property, and the scale's hint says so. a still scale
  -- applies over the row as it does over the beam's own keypoints, or the
  -- row's first write dropped it
  if props.Transparency.animated and not tScale.animated then
    const still = tScale.at(0)

    bind(props.Transparency, function(v: NumberSequence)
      obj.Transparency = if still == 1 then v else scaledSequence(v, still)
    end)
  end

  bind(texLength, function(v: number)
    obj.TextureLength = v
  end)

  local lengthScaleStart = lengthScale.at(0)

  if lengthScale.animated then
    bind(lengthScale, setLengthScale)
  elseif lengthScaleStart ~= 1 then
    setLengthScale(lengthScaleStart)
  end

  -- each length as its row last gave it, before the model's growth, and the
  -- model's scale it was given at: a lane's at the model's rest, since the
  -- engine scales only the beam's own property, and the property's where the
  -- model stood as it was read. a spin's first ScaleTo runs before the read,
  -- so a lane's width over a Scale rising from 0.001 grew by a thousand
  const lengths: { [string]: number } = {}
  const bases: { [string]: number } = {}
  local scaledNow = scaledFrom

  const function grownOf(name: string): number
    const base = bases[name]

    return if base ~= nil and scaledNow ~= nil then scaledNow / base else 1
  end

  const function lengthOf(name: string, track: reader.Track)
    bases[name] = if track.has("start") then restedAt else scaledFrom

    return function(v: number)
      lengths[name] = v;
      (obj :: any)[name] = v * grownOf(name)
    end
  end

  bind(width0, lengthOf("Width0", width0))
  bind(width1, lengthOf("Width1", width1))
  bind(curve0, lengthOf("CurveSize0", curve0))
  bind(curve1, lengthOf("CurveSize1", curve1))

  -- Model:ScaleTo, which a Model effect's Scale row calls every frame, grows
  -- the attachments and the beam in the model but never this copy, which
  -- plays in the container: a ring of bent beams grown that way kept its
  -- curves and widths and drew a diamond. the copy follows the model's
  -- scale instead, from where it stood when the rows were read. a nested
  -- model's own scale already counts every model above it (measured)
  const thrown = obj.Attachment0 ~= ref.Attachment0

  if model ~= nil or nests ~= nil then
    lifetime.step(scope, function()
      if model ~= nil and scaledFrom ~= nil then
        const now = model:GetScale()

        if now ~= scaledNow then
          scaledNow = now

          for name, v in lengths do
            (obj :: any)[name] = v * grownOf(name)
          end
        end
      end

      -- a throwaway follows where its authored end stands as the model
      -- grows and, for a nested end, as the attachments between move
      if not thrown then
        return
      end

      const at0, at1 = based()

      if at0 == cf0 and at1 == cf1 then
        return
      end

      cf0, cf1 = at0, at1
      setLengthScale(stretch)
    end)
  end

  const function setTexture(texture: string)
    obj.Texture = texture
  end

  const function running(): boolean
    return enabled_effects.ticking(token)
  end

  -- a constant beam waits for its flipbook to finish its own cycle
  const frames = if constant then lifetime.join(scope) else nil
  const flipbookDuration = if frames ~= nil
    then flipbook_rows.run(scope, ref, attrs, duration, setTexture, running, lifetime.add(frames))
    else flipbook_rows.play(scope, ref, attrs, duration, setTexture)

  -- after the flipbook's first frame: on a beam with no texture yet the call
  -- does nothing. a still row is written once, here; a modifier writes it
  -- every frame from here on
  bind(attrs.TextureOffset, setTexOffset)

  -- a Speed resting at 0 for good ends the beam rather than holding it
  if frames ~= nil then
    const cycle = cycleOf(bound, duration)
    const cycled = ctx.cycled

    -- the ends of the drivers the cycle playing started, and of the cycle
    -- before it, kept a frame past its wrap: the new drivers write first a
    -- frame after they start, and ended at once the old ones would put the
    -- copy back for that frame. the run's release ends both
    local playing: { () -> () }? = nil
    local ending: { () -> () }? = nil
    local turned = -1

    const function finish(ends: { () -> () }?)
      for _, done in ends or {} do
        done()
      end
    end

    if cycled ~= nil then
      lifetime.defer(scope, function()
        const was, now = ending, playing

        ending, playing = nil, nil
        finish(was)
        finish(now)
      end)
    end

    tween.cycle(scope, cycle, duration, running, function(at: number, turn: number)
      if ending ~= nil then
        const was = ending

        ending = nil
        finish(was)
      end

      -- each cycle plays the queues no row owns as one emit would; the turn
      -- only counts up, so a switch off that lands on a cycle's end starts
      -- nothing more
      if cycled ~= nil and turn > turned then
        turned = turn
        ending = playing
        playing = {}
        cycled(obj, playing, if cycle > 0 then cycle else duration)
      end

      for _, entry in bound do
        entry[2](entry[1].at(at))
      end
    end)

    lifetime.awaitJoin(frames)
  else
    tween.wait(scope, curve.new(math.max(duration, flipbookDuration), "linear"))
  end

  if emitOnFinish then
    scope.effects.emitOnFinish(emitOnFinish, finishHost(scope, ref, obj), scope.depth + 1, scope, children)
  end

  lifetime.awaitJoin(children)
end

return play
