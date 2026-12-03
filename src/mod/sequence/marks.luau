local marks = {}

function marks.crossed(frames: { number }, from: number, to: number, first: boolean): { number }
  const hit = {}

  if to < from then
    return hit
  end

  for i, frame in frames do
    if frame <= to and (frame > from or (first and frame == from)) then
      table.insert(hit, i)
    end
  end

  return hit
end

return marks
