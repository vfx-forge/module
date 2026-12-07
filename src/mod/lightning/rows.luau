const knob = require("@mod/knob")
const curves = require("@mod/curves")
const path_curve = require("@mod/common/path_curve")

-- an unset Path: two points and no handle, which leaves the bolt straight
const STRAIGHT = (path_curve.fromPlain({ { position = { 0, 0, 0 } }, { position = { 0, -20, 0 } } })) :: path_curve.Curve

const rows = {}

rows.STRAIGHT = STRAIGHT

const function always(): boolean
  return true
end

const function notDirection(_: any, attrs: any): boolean
  return attrs.Target ~= "Direction"
end

const function notEnd(_: any, attrs: any): boolean
  return attrs.Target ~= "End"
end

const function notGround(_: any, attrs: any): boolean
  return attrs.Target ~= "Ground"
end

const function unshaped(_: any, attrs: any): boolean
  return attrs.Shape == "None"
end

-- a box takes the whole of itself
const function whole(_: any, attrs: any): boolean
  return attrs.Shape == "None" or attrs.Shape == "Box"
end

-- only a bolt shooting out of its start faces anywhere
const function unaimed(_: any, attrs: any): boolean
  return attrs.Shape == "None" or attrs.Target ~= "Direction"
end

-- Rate paces an EmitDuration window as well as the loop
const function loopless(_: any, attrs: any): boolean
  const duration = attrs.EmitDuration

  return attrs.Enabled == false and not (type(duration) == "number" and duration > 0)
end

-- one bolt that stays while the loop or a Duration runs, so nothing is paced and nothing holds for a set time
const function lasting(_: any, attrs: any): boolean
  return attrs.Continuous == true and not loopless(_, attrs)
end

const function paced(_: any, attrs: any): boolean
  return loopless(_, attrs) or lasting(_, attrs)
end

const function instant(_: any, attrs: any): boolean
  return attrs.Appear == "Instant"
end

-- an animated row reaches a rule as a Track, a plain read as its value
const function read(attrs: any, name: string): any
  const value = attrs[name]

  if type(value) == "table" then
    return value.value
  end

  return value
end

const function forkless(_: any, attrs: any): boolean
  const forks = read(attrs, "Forks")

  return forks ~= nil and math.floor(forks) <= 0 and not (type(attrs.Forks) == "table" and attrs.Forks.animated)
end

const function flowing(_: any, attrs: any): boolean
  return read(attrs, "Motion") == "Flow"
end

const function jittering(_: any, attrs: any): boolean
  return read(attrs, "Motion") == "Jitter"
end

const function tube(_: any, attrs: any): boolean
  return read(attrs, "Style") == "Tube"
end

rows.layout = {
  { title = "Emit", entries = { "EmitDelay", "EmitDuration", "Count", "Enabled", "Continuous", "Rate" } },
  {
    title = "Path",
    entries = {
      "Target",
      "EndPoint",
      "Length",
      "Spread",
      "Reach",
      "Jagged",
      "Detail",
      { action = "edit_path", label = "Edit Curve" },
      { action = "toggle_paths", label = "Show Paths" },
    },
  },
  { title = "Shape", entries = { "Shape", "EmissionDirection", "ShapeStyle", "ShapePartial", "ShapeFace" } },
  { title = "Offset", entries = { "StartOffset", "EndOffset" } },
  { title = "Motion", entries = { "Motion", "Jitter", "FlowSpeed" } },
  { title = "Forks", entries = { "Forks", "ForkLength", "Latch" } },
  { title = "Look", entries = { "Style", "Width", "Taper" } },
  { title = "Color", entries = { "Gradient", "Heat", "GradientRestart" } },
  { title = "Glow", entries = { "Glow" }, hidden = tube },
  { title = "Light", entries = { "Light", "LightColor" } },
  { title = "Appear", entries = { "Appear", "AppearTime", "AppearCurve" } },
  { title = "Hold", entries = { "Hold", "Restrikes" }, hidden = lasting },
  { title = "Disappear", entries = { "Disappear", "DisappearTime", "DisappearCurve" } },
  { title = "Impact", entries = { "ImpactFacing" } },
}

-- the glow shell is drawn outside Tube while Glow can show
function rows.glowing(style: string, glow: { value: number, animated: boolean })
  return style ~= "Tube" and (glow.value > 0 or glow.animated)
end

rows.attributes = {
  EmitDelay = knob(0):min(0):unit("seconds"):ranged():label("Delay"):hint("Seconds before the first bolt strikes."),
  EmitDuration = knob(0)
    :min(0)
    :unit("seconds")
    :label("Duration")
    :hint("Seconds the loop plays at Rate when the lightning is emitted. 0 emits it once."),
  Count = knob(1)
    :min(1)
    :whole()
    :mod()
    :label("Count")
    :hint("Bolts each emit makes, each with its own shape and timing. 1 to 5 reads as one storm."),
  Enabled = knob(false):label("Enabled"):hint("Keeps striking on a loop while on, a new emit at the rate below."),
  Continuous = knob(false):hidden(loopless):label("Continuous"):hint(
    "One bolt stays and keeps moving while Enabled is on, or for the Duration, instead of a new bolt at the rate. It disappears once Enabled goes off."
  ),
  Rate = knob(5)
    :min(0)
    :unit("perSecond")
    :hidden(paced)
    :label("Rate")
    :hint("Emits a second while the loop or a Duration runs. 2 to 10 crackles."),
  Target = knob("End"):options({ "Direction", "End", "Ground" }):label("Target"):hint(
    "Where the bolt ends. Direction shoots along the attachment's up axis, End runs to the End point, or without one to the End attachment inside it, and follows it, Ground strikes the nearest surface below."
  ),
  EndPoint = knob():instance({ "Attachment" }):hidden(notEnd):label("End point"):hint(
    "An attachment anywhere in the place for the bolt to run to and follow. Empty runs to the End attachment inside the lightning."
  ),
  Path = knob(STRAIGHT):path():hidden(always):label("Curve"):hint(
    "The curve the bolt follows from its start to its end, drawn with Edit Curve and stretched to wherever the end is. Two points and no handle keep the bolt straight."
  ),
  Length = knob(20)
    :min(0)
    :unit("studs")
    :hidden(notDirection)
    :mod()
    :label("Length")
    :hint("How far the bolt reaches along the up axis."),
  Spread = knob(Vector2.zero)
    :hidden(notDirection)
    :mod()
    :label("Spread")
    :hint("Degrees each bolt may tilt away from the up axis, around x and y. 0 aims every bolt the same way."),
  Reach = knob(30)
    :min(1)
    :unit("studs")
    :hidden(notGround)
    :mod()
    :label("Reach")
    :hint("How far below the attachment a surface is looked for. Nothing found, the bolt ends in the air."),
  Shape = knob("None"):options({ "None", "Box", "Cylinder", "Disc", "Sphere" }):label("Shape"):hint(
    "Where each bolt starts. None starts every bolt at the lightning. Any other shape is laid in the part the lightning is in and sized by that part, so resizing the part resizes the shape; it starts each bolt somewhere in it, anew on every strike. On End and Ground the ends stay where the Target puts them; on Direction each bolt shoots out of its start the way Face says."
  ),
  EmissionDirection = knob("Top")
    :options({ "Back", "Bottom", "Front", "Left", "Right", "Top" })
    :hidden(unshaped)
    :label("Side")
    :hint(
      "Which side of the part is the shape's front: the face a box or a disc starts bolts on with Surface, and the cap a partial sphere keeps."
    ),
  ShapeStyle = knob("Volume")
    :options({ "Volume", "Surface" })
    :hidden(unshaped)
    :label("Style")
    :hint("Whether bolts start anywhere inside the shape or only on its surface."),
  ShapePartial = knob(1):min(0):max(1):slider():hidden(whole):label("Partial"):hint(
    "How much of the shape bolts start in: a sphere's cap around Side, a disc's ring, a cylinder's narrowing end. 1 is the whole shape."
  ),
  ShapeFace = knob("Outward"):options({ "Outward", "Inward", "InAndOut" }):hidden(unaimed):label("Face"):hint(
    "Which way each bolt shoots from its start: out of the shape, into it, or either at random. Spread tilts it from there."
  ),
  StartOffset = knob(Vector3.zero):unit("studs"):mod():label("Start"):hint(
    "Moves where the bolt starts, in studs along the attachment's axes, while its end stays put. A random modifier starts each bolt somewhere else."
  ),
  EndOffset = knob(Vector3.zero):unit("studs"):mod():label("End"):hint(
    "Moves where the bolt ends, in studs along the attachment's axes, whatever Start does. On Ground it moves where the surface is looked for. A random modifier scatters the ends."
  ),
  Jagged = knob(0.1):min(0):max(0.5):slider():mod():label("Jagged"):hint(
    "How far the zigzags stray, as a share of the bolt's length. 0 is straight, 0.05 to 0.2 reads as lightning."
  ),
  Detail = knob(16)
    :min(2)
    :max(32)
    :whole()
    :mod()
    :label("Detail")
    :hint("Segments in the main bolt. More makes finer zigzags; 8 to 24 looks right."),
  Jitter = knob(15)
    :min(0)
    :unit("perSecond")
    :hidden(flowing)
    :mod()
    :label("Jitter")
    :hint("Times a second the bolt takes a new zigzag while it shows. 0 keeps one shape."),
  Motion = knob("Jitter")
    :options({ "Jitter", "Flow" })
    :label("Mode")
    :hint("Jitter takes a new zigzag several times a second. Flow slides the kinks along the bolt like a wave."),
  FlowSpeed = knob(1)
    :unit("perSecond")
    :hidden(jittering)
    :mod()
    :label("Speed")
    :hint("Bolt lengths a second the kinks slide. Negative flows back toward the origin."),
  Forks = knob(3)
    :min(0)
    :max(8)
    :whole()
    :mod()
    :label("Amount")
    :hint("Branches leaving the middle of the bolt. 0 makes none."),
  ForkLength = knob(0.3)
    :min(0.05)
    :max(1)
    :slider()
    :hidden(forkless)
    :mod()
    :label("Length")
    :hint("How long the branches are, as a share of the bolt's length."),
  Latch = knob(0):min(0):unit("studs"):hidden(forkless):mod():label("Latch"):hint(
    "Branches bend onto a surface within this many studs of their tip and strike it. 0 keeps them in the air."
  ),
  Style = knob("Tube"):options({ "Tube", "Glow", "Segments" }):label("Style"):hint(
    "Tube is the bright core alone. Glow wraps it in a soft shell of the bolt's color. Segments builds the bolt from blocky parts, which also work where meshes are not allowed."
  ),
  Width = knob(0.7)
    :min(0)
    :unit("studs")
    :mod()
    :label("Width")
    :hint("How thick the bolt is where it starts. 0.3 to 1.5 for most bolts."),
  Taper = knob(0)
    :min(0)
    :max(1)
    :slider()
    :mod()
    :label("Taper")
    :hint("How thick each tip is, as a share of where it starts. 1 keeps the width all the way."),
  Gradient = knob(ColorSequence.new(Color3.new(1, 1, 1))):mod():label("Color"):hint(
    "The bolt's color from the origin to the tip. One color paints the whole bolt, more keys shift it along its length. The glow shows it as it is, the core whitened by Heat."
  ),
  Heat = knob(0.8):min(0):max(1):slider():mod():label("Heat"):hint(
    "How white-hot the core is. 0 makes the core the bolt's color, 1 a white center with the color only in the glow around it."
  ),
  GradientRestart = knob(true):hidden(forkless):label("Restart on forks"):hint(
    "Each fork starts the color over, as if it were a bolt of its own. Off carries it on from where the fork leaves the bolt."
  ),
  Glow = knob(1):min(0):max(1):slider():mod():label("Strength"):hint(
    "How strong the soft glow of the bolt's color around the core is. 0 leaves the bare core, 1 is the strongest."
  ),
  Light = knob(0)
    :min(0)
    :mod()
    :label("Brightness")
    :hint("How bright a light flashes at the bolt's middle. 0 casts none, 2 to 10 lights the scene."),
  LightColor = knob(Color3.new(1, 1, 1))
    :mod()
    :label("Color")
    :hint("Color of the light the bolt casts on what is around it."),
  Appear = knob("Strike"):options({ "Instant", "Grow", "Strike" }):label("Mode"):hint(
    "How the bolt shows. Instant is whole at once, Grow draws it from the origin out, Strike grows a faint leader and then flashes."
  ),
  AppearTime = knob(NumberRange.new(0.06, 0.1))
    :min(0)
    :unit("seconds")
    :hidden(instant)
    :label("Time")
    :hint("Seconds the bolt takes to reach its end, picked between the two for each bolt."),
  AppearCurve = knob(curves.PRESETS.linear)
    :curve("linear")
    :hidden(instant)
    :label("Curve")
    :hint("How the growth speeds up or slows down on its way out."),
  Hold = knob(NumberRange.new(0.2, 0.3))
    :min(0)
    :unit("seconds")
    :label("Time")
    :hint("Seconds the whole bolt stays, picked between the two for each bolt."),
  Restrikes = knob(1)
    :min(0)
    :whole()
    :mod()
    :label("Restrikes")
    :hint("Times the bolt blinks out and strikes again in a new shape while it holds. 0 to 3."),
  Disappear = knob("Thin"):options({ "Thin", "Fade", "Retract", "Recoil" }):label("Mode"):hint(
    "How the bolt goes. Thin narrows it to nothing, Fade fades the bolt out at full width, Retract lets go of the origin first, Recoil pulls the tips back in."
  ),
  DisappearTime = knob(0.25):min(0):unit("seconds"):mod():label("Time"):hint("Seconds the bolt takes to go."),
  DisappearCurve = knob(curves.PRESETS.easeIn)
    :curve("easeIn")
    :label("Curve")
    :hint("How the disappearance speeds up or slows down."),
  ImpactFacing = knob("Surface"):options({ "Surface", "Bolt", "Upright" }):label("Facing"):hint(
    "How effects in EmitOnImpact are turned. Surface lies them on what was hit, Bolt points them along the bolt, Upright keeps them level."
  ),
}

return rows
