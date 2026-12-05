const format = require("@mod/sequence/format")
const marks = require("@mod/sequence/marks")

export type Mark = { frame: number, kind: "part" | "clip" | "off" | "event", index: number }

export type Plan = {
  fps: number,
  length: number,
  marks: { Mark },
  parts: { format.Item },
  clips: { format.Item },
  events: { format.Item },
}

export type Reading = { time: number, playing: boolean, speed: number, length: number, looped: boolean }

export type Clock = {
  frame: number,
  lap: number,
  started: boolean,
  seen: boolean,
  following: boolean,
  ended: boolean,
  speed: number,
}

const timeline = {}

-- on one frame a part comes first, then a clip, then its off, then an event
const RANK = { part = 1, clip = 2, off = 3, event = 4 }

-- the frames list marks.crossed wants, built once per plan
const framesOf = setmetatable({}, { __mode = "k" }) :: { [Plan]: { number } }

const function frames(plan: Plan): { number }
  const cached = framesOf[plan]

  if cached then
    return cached
  end

  const list = table.create(#plan.marks)

  for i, mark in plan.marks do
    list[i] = mark.frame
  end

  framesOf[plan] = list

  return list
end

const function collect(plan: Plan, from: number, to: number, first: boolean): { Mark }
  const out = {}

  for _, i in marks.crossed(frames(plan), from, to, first) do
    table.insert(out, plan.marks[i])
  end

  return out
end

function timeline.plan(data: format.Data): Plan
  const plan: Plan = { fps = data.fps, length = data.length, marks = {}, parts = {}, clips = {}, events = {} }

  const function add(frame: number, kind: string, index: number)
    table.insert(plan.marks, { frame = frame, kind = kind, index = index } :: Mark)
  end

  for _, group in data.groups do
    for _, item in group.items do
      if item.kind == format.PART then
        table.insert(plan.parts, item)
        add(if item.keys[1] then item.keys[1].frame else 0, "part", #plan.parts)
      elseif item.kind == format.CLIP then
        table.insert(plan.clips, item)
        add(item.frame, "clip", #plan.clips)

        if item.mode == format.HOLD then
          add(math.min(item.ending or item.frame, data.length), "off", #plan.clips)
        end
      elseif item.kind == format.EVENT then
        table.insert(plan.events, item)
        add(item.frame, "event", #plan.events)
      end
    end
  end

  -- table.sort is not stable, so ties break on the list index
  const order = {}

  for i, mark in plan.marks do
    order[mark] = i
  end

  table.sort(plan.marks, function(a, b)
    if a.frame ~= b.frame then
      return a.frame < b.frame
    end

    if a.kind ~= b.kind then
      return RANK[a.kind] < RANK[b.kind]
    end

    return order[a] < order[b]
  end)

  return plan
end

function timeline.start(plan: Plan, offset: number, following: boolean): Clock
  return {
    frame = offset,
    lap = 0,
    started = false,
    seen = false,
    following = following,
    ended = false,
    speed = 1,
  }
end

-- moves the clock to a frame and returns what it crossed, the very first step from before everything
const function advance(clock: Clock, plan: Plan, to: number): { Mark }
  const first = not clock.started
  const from = if first then -math.huge else clock.frame

  clock.started = true
  clock.frame = to

  return collect(plan, from, to, first)
end

function timeline.own(clock: Clock, plan: Plan, seconds: number): { Mark }
  const hit = advance(clock, plan, clock.frame + seconds * plan.fps)

  if clock.frame > plan.length then
    clock.ended = true
  end

  return hit
end

function timeline.follow(clock: Clock, plan: Plan, reading: Reading, offset: number, seconds: number): { Mark }
  if not clock.following then
    return timeline.own(clock, plan, seconds)
  end

  const fps = plan.fps

  if not reading.playing then
    if not clock.seen then
      clock.speed = 1

      return advance(clock, plan, offset)
    end

    -- a stopped track may read 0 after a natural end, so the last frame it reached counts too
    const reached = math.max(reading.time, (clock.frame - offset) / fps)

    clock.following = false
    clock.speed = 1

    if reached >= reading.length - 1 / fps then
      return advance(clock, plan, math.max(clock.frame, offset + reading.length * fps))
    end

    clock.ended = true

    return {}
  end

  clock.seen = true
  clock.speed = reading.speed

  const frame = offset + reading.time * fps

  if reading.looped and clock.started and frame < clock.frame then
    clock.lap += 1

    const hit = collect(plan, clock.frame, offset + reading.length * fps, false)

    for _, mark in collect(plan, offset, frame, true) do
      table.insert(hit, mark)
    end

    clock.frame = frame

    return hit
  end

  return advance(clock, plan, frame)
end

return timeline
