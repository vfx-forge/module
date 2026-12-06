const common = {}

-- the order a frame serves what shares its budget in: the longest waiting
-- first, by the frame each was last served (`served[i]`), and in their own
-- order among those served on the same frame. served this way, each of `n`
-- that `c` a frame are served from waits at most ceil(n / c) frames. into
-- `into` when given, which is cleared first
function common.order(served: { number }, into: { number }?): { number }
  const order = into or table.create(#served)

  table.clear(order)

  const first = served[1]
  local even = true

  for _, frame in served do
    if frame ~= first then
      even = false

      break
    end
  end

  if even then
    for i = 1, #served do
      order[i] = i
    end

    return order
  end

  -- the frames they were served on, ranked, then each laid out after
  -- every one served earlier, keeping their own order
  const frames: { number } = {}
  const rank: { [number]: number } = {}

  for _, frame in served do
    if rank[frame] == nil then
      rank[frame] = 0
      table.insert(frames, frame)
    end
  end

  table.sort(frames)

  const slots: { number } = table.create(#frames, 0)

  for i, frame in frames do
    rank[frame] = i
  end

  for _, frame in served do
    const r = rank[frame]

    slots[r] += 1
  end

  local start = 1

  for r = 1, #frames do
    const count = slots[r]

    slots[r] = start
    start += count
  end

  for i, frame in served do
    const r = rank[frame]

    order[slots[r]] = i
    slots[r] += 1
  end

  return order
end

return common
