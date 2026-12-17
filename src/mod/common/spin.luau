const common = {}

-- a piece's turn after spinning `spin` radians a second for `dt` seconds
-- about the axes its Rotation is drawn on, not its own: the spin is one
-- angular velocity put before the turn, so two axes at once turn it about
-- the one axis between them, and any frame rate's steps add up to the same
-- pose as one step of their sum
function common.step(rotation: CFrame, spin: vector, dt: number): CFrame
  const rate = vector.magnitude(spin)

  if rate <= 0 or dt == 0 then
    return rotation
  end

  return CFrame.fromAxisAngle(Vector3.new(spin.x, spin.y, spin.z) / rate, rate * dt) * rotation
end

return common
