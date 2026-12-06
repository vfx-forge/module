const camera_track = {}

camera_track.VERSION = 1

export type Sample = { cframe: CFrame, fov: number, cut: boolean }
export type Track = { fps: number, first: number, samples: { Sample } }

const MAGIC = "FCAM"
const HEADER = 18
const STRIDE = 23
const QUAT = 32767
const FOV_STEPS = 100

-- the raw bytes ride as they are; wrap and unwrap here if an attribute ever refuses them
const function pack(bytes: buffer): string
  return buffer.tostring(bytes)
end

const function unpack(text: string): buffer
  return buffer.fromstring(text)
end

const function quaternionOf(cframe: CFrame): (number, number, number, number)
  const _, _, _, r00, r01, r02, r10, r11, r12, r20, r21, r22 = cframe:GetComponents()
  const trace = r00 + r11 + r22

  local x, y, z, w

  if trace > 0 then
    const s = math.sqrt(trace + 1) * 2

    w = s / 4
    x = (r21 - r12) / s
    y = (r02 - r20) / s
    z = (r10 - r01) / s
  elseif r00 > r11 and r00 > r22 then
    const s = math.sqrt(1 + r00 - r11 - r22) * 2

    w = (r21 - r12) / s
    x = s / 4
    y = (r01 + r10) / s
    z = (r02 + r20) / s
  elseif r11 > r22 then
    const s = math.sqrt(1 + r11 - r00 - r22) * 2

    w = (r02 - r20) / s
    x = (r01 + r10) / s
    y = s / 4
    z = (r12 + r21) / s
  else
    const s = math.sqrt(1 + r22 - r00 - r11) * 2

    w = (r10 - r01) / s
    x = (r02 + r20) / s
    y = (r12 + r21) / s
    z = s / 4
  end

  const length = math.sqrt(x * x + y * y + z * z + w * w)

  if w < 0 then
    return -x / length, -y / length, -z / length, -w / length
  end

  return x / length, y / length, z / length, w / length
end

function camera_track.encode(track: Track): string
  const count = #track.samples

  if count < 1 then
    error("a camera track needs at least one sample", 2)
  end

  const bytes = buffer.create(HEADER + count * STRIDE)

  buffer.writestring(bytes, 0, MAGIC)
  buffer.writeu8(bytes, 4, camera_track.VERSION)
  buffer.writeu8(bytes, 5, 0)
  buffer.writef32(bytes, 6, track.fps)
  buffer.writeu32(bytes, 10, track.first)
  buffer.writeu32(bytes, 14, count)

  for i, sample in track.samples do
    const at = HEADER + (i - 1) * STRIDE
    const x, y, z, w = quaternionOf(sample.cframe)
    const position = sample.cframe.Position
    const fov = math.clamp(math.round(sample.fov * FOV_STEPS), FOV_STEPS, 120 * FOV_STEPS)

    buffer.writef32(bytes, at, position.X)
    buffer.writef32(bytes, at + 4, position.Y)
    buffer.writef32(bytes, at + 8, position.Z)
    buffer.writei16(bytes, at + 12, math.round(x * QUAT))
    buffer.writei16(bytes, at + 14, math.round(y * QUAT))
    buffer.writei16(bytes, at + 16, math.round(z * QUAT))
    buffer.writei16(bytes, at + 18, math.round(w * QUAT))
    buffer.writeu16(bytes, at + 20, fov)
    buffer.writeu8(bytes, at + 22, if sample.cut then 1 else 0)
  end

  return pack(bytes)
end

function camera_track.decode(text: string): (Track?, string?)
  if #text < HEADER then
    return nil, `camera track length {#text} is shorter than its header ({HEADER})`
  end

  const bytes = unpack(text)

  if buffer.readstring(bytes, 0, 4) ~= MAGIC then
    return nil, "not a camera track"
  end

  const version = buffer.readu8(bytes, 4)

  if version > camera_track.VERSION then
    return nil, `camera track format {version} is newer than this forge-vfx reads ({camera_track.VERSION})`
  end

  const count = buffer.readu32(bytes, 14)

  if count < 1 or #text ~= HEADER + count * STRIDE then
    return nil, `camera track length {#text} does not fit {count} samples ({HEADER + count * STRIDE})`
  end

  const samples = table.create(count)

  for i = 1, count do
    const at = HEADER + (i - 1) * STRIDE
    const x = buffer.readi16(bytes, at + 12) / QUAT
    const y = buffer.readi16(bytes, at + 14) / QUAT
    const z = buffer.readi16(bytes, at + 16) / QUAT
    const w = buffer.readi16(bytes, at + 18) / QUAT
    const length = math.sqrt(x * x + y * y + z * z + w * w)

    samples[i] = {
      cframe = CFrame.new(
        buffer.readf32(bytes, at),
        buffer.readf32(bytes, at + 4),
        buffer.readf32(bytes, at + 8),
        x / length,
        y / length,
        z / length,
        w / length
      ),
      fov = buffer.readu16(bytes, at + 20) / FOV_STEPS,
      cut = bit32.band(buffer.readu8(bytes, at + 22), 1) == 1,
    }
  end

  return {
    fps = buffer.readf32(bytes, 6),
    first = buffer.readu32(bytes, 10),
    samples = samples,
  }
end

function camera_track.at(track: Track, frame: number): (CFrame?, number?)
  const count = #track.samples
  const offset = frame - track.first

  if offset < 0 or offset > count - 1 then
    return nil, nil
  end

  const index = math.floor(offset) + 1
  const from = track.samples[index]
  const to = track.samples[index + 1]
  const alpha = offset - (index - 1)

  if to == nil or from.cut or alpha == 0 then
    return from.cframe, from.fov
  end

  return from.cframe:Lerp(to.cframe, alpha), from.fov + (to.fov - from.fov) * alpha
end

return camera_track
