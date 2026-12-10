-- a param's rule, run with the read's ctx and the other params
export type Rule = (ctx: Ctx, attrs: any, props: any) -> any

-- what a number param measures
export type Unit =
  | "seconds"
  | "perSecond"
  | "perSecondSquared"
  | "studs"
  | "studsPerSecond"
  | "studsPerSecondSquared"
  | "studsCubedPerSecondSquared"

-- the built-ins an effect is grouped with in the adder
export type Category = "emitters" | "meshes" | "paths" | "shockwaves" | "camera" | "motion"

-- a param: one row in the panel and one value in attrs or props
export type Knob = {
  -- the lowest value, a number or one of the value's own type
  min: (self: Knob, value: any) -> Knob,
  -- the highest value, a number or one of the value's own type
  max: (self: Knob, value: any) -> Knob,
  -- older names the value is still read under
  aliases: (self: Knob, ...string) -> Knob,
  -- the strings a text param may hold, shown as a dropdown
  options: (self: Knob, list: { string }) -> Knob,
  -- the row's name in the panel
  label: (self: Knob, text: string) -> Knob,
  -- the row's tooltip
  hint: (self: Knob, text: string) -> Knob,
  -- a curve param edited in the curve editor, starting as this preset
  curve: (self: Knob, preset: string) -> Knob,
  -- what the number measures
  unit: (self: Knob, unit: Unit) -> Knob,
  -- hides the row while the rule answers true
  hidden: (self: Knob, rule: Rule) -> Knob,
  -- locks the row to its default while the rule answers true
  readonly: (self: Knob, rule: Rule) -> Knob,
  -- a param that holds an instance the artist picks, read as nil until one is. classes are matched with IsA; none takes any instance
  instance: (self: Knob, classes: { string }?) -> Knob,
  -- a number param drawn as a slider, dragged from low to high (its min and max when left out); a typed value still clamps to min and max
  slider: (self: Knob, low: number?, high: number?) -> Knob,
  -- decimals the panel's field shows for a number param, a whole number from 0 to 4, zeros kept; only the text rounds
  places: (self: Knob, count: number) -> Knob,
  -- a number param drawn as a seed: a field and a reroll button; any number is a seed, within the knob's own min and max when it has them
  seed: (self: Knob) -> Knob,
  -- a value modifiers can animate, read as a Track, with default modifiers made by sdk.mod
  mod: (self: Knob, ...Mod) -> Knob,
  -- whether a Color3 or ColorSequence param follows a recolor, the color picker's or api.recolor's; one follows
  -- unless declared :recolor(false)
  recolor: (self: Knob, on: boolean?) -> Knob,
}

-- a default modifier on an animated param
export type Mod = {
  -- seconds it runs, or a rule answering them
  duration: (self: Mod, seconds: number | Rule) -> Mod,
  -- the preset or curve param value it eases with
  curve: (self: Mod, shape: string | Rule) -> Mod,
  -- seconds it waits before it starts
  delay: (self: Mod, seconds: number | Rule) -> Mod,
  -- "start" or "end", the moment of the effect it runs from
  lane: (self: Mod, name: string) -> Mod,
}

-- what params answers
export type Params = {
  -- params stored as attributes, by name
  attributes: { [string]: Knob }?,
  -- params that are properties of the emitted instance, by property name
  properties: { [string]: Knob }?,
}

-- an animated param's value
export type Track = {
  -- the param's own value, the one the panel holds, which its modifiers run from or to; its value at a time is at(t)
  value: any,
  -- false when no modifier moves it
  animated: boolean,
  -- seconds the modifiers run
  duration: number,
  -- the value at a time in seconds; call it as track:at(t)
  at: (self: Track, elapsed: number) -> any,
  -- the same param with its random modifiers drawn again, for a piece that should not share the emit's draw
  redraw: (self: Track) -> Track,
}

-- what emit is handed about the instance it plays
export type Ctx = {
  -- the instance being emitted
  ref: Instance,
  -- the effect's length in seconds, from duration, else 1
  duration: number,
  -- true when an Enabled loop emitted it
  constant: boolean?,
}

-- a value over time
export type Curve = {
  -- seconds it runs
  duration: number,
  -- the value at t, 0 to 1 over the curve
  at: (self: Curve, t: number) -> number,
}

-- what sdk.curve shapes a curve with: a preset's name, a curve param's value, a chain of vectors, or a function of t from 0 to 1
export type CurveShape = string | buffer | { vector } | (t: number) -> number

-- one property or attribute this effect writes, handed over between overlapping emits and put back at the end
export type Writer = {
  -- writes the value now
  set: (self: Writer, value: any) -> (),
}

-- a group of pieces the effect waits for
export type Join = {}

-- a 3D path through a chain of points
export type Bezier = {
  -- new points, in the same format
  set: (self: Bezier, points: { vector }) -> (),
  -- the point at t, 0 to 1 with each segment an equal share
  at: (self: Bezier, t: number) -> vector,
  -- the point u of the way along by distance, 0 to 1
  atUniform: (self: Bezier, u: number) -> vector,
  -- the length in studs
  length: (self: Bezier) -> number,
  -- the unit direction of travel at t, zero where the path stands still
  tangent: (self: Bezier, t: number) -> vector,
}

-- where a shape draws its point
export type ShapeOptions = {
  -- on the surface rather than inside
  surface: boolean?,
  -- how much of the shape it draws from, 0 to 1: a cylinder's narrowed end, a sphere's cap, a disc's ring
  partial: number?,
  -- the way the shape faces, Top when none is given
  normal: Enum.NormalId?,
  -- the same seed draws the same point
  seed: number?,
}

-- a random point in a shape at cframe with size, in world space
export type ShapeFunction = (cframe: CFrame, size: Vector3, options: ShapeOptions?) -> Vector3

-- what every method of a custom effect is handed first
export type V1 = {
  -- a param with its default value, or a rule answering it
  knob: (default: any) -> Knob,
  -- default modifiers for an animated param
  mod: {
    -- runs from value to the param's own value
    from: (value: any) -> Mod,
    -- runs from the param's own value to value
    to: (value: any) -> Mod,
  },
  -- waits seconds of effect time, and answers the seconds waited
  wait: (ctx: Ctx, seconds: number) -> number,
  -- calls fn every frame with the frame's seconds and the seconds since the step began, and answers a function that stops it.
  -- pass "late" runs it after the camera has moved, for anything placed against the camera
  step: (ctx: Ctx, fn: (dt: number, elapsed: number) -> (), pass: ("early" | "late")?) -> () -> (),
  -- a curve running for duration seconds
  curve: (duration: number, shape: CurveShape, options: {}?) -> Curve,
  -- plays the curve on effect time, calling fn with each value; the effect waits for it
  tween: (ctx: Ctx, curve: Curve, fn: (alpha: number) -> ()) -> (),
  -- cleans thing up when the effect ends: an instance, a connection, a function or a thread
  hold: <T>(ctx: Ctx, thing: T) -> T,
  -- the part this effect parents what it makes under, workspace.Terrain.VFXForge.<id>; attachments, parts and sounds
  -- work under it as under Terrain
  container: (ctx: Ctx) -> BasePart,
  -- a group of pieces the effect waits for
  join: (ctx: Ctx) -> Join,
  -- runs fn on a thread of its own, counted into join
  spawn: (join: Join, fn: (...any) -> (), ...any) -> (),
  -- waits until every piece of join is done
  await: (join: Join) -> (),
  -- emits instance as a nested effect the effect waits for
  emit: (ctx: Ctx, instance: Instance) -> (),
  -- a writer for a property of obj
  getWriter: (ctx: Ctx, obj: Instance, property: string) -> Writer,
  -- a writer for an attribute of obj
  getAttributeWriter: (ctx: Ctx, obj: Instance, name: string) -> Writer,
  -- runs the effect's time at a param declared with :mod()
  speed: (ctx: Ctx, track: Track) -> (),
  -- plays the effect's Enabled loop for seconds of effect time, a tick at once and one every 1 / Rate after, and returns once
  -- the last tick has ended; constant modules only, and never from a tick, whose ctx.constant is true
  window: (ctx: Ctx, seconds: number) -> (),
  -- writes a param's value now, and every frame while modifiers move it; the effect waits for it
  apply: (ctx: Ctx, row: any, write: (value: any) -> ()) -> (),
  -- the attrs and props as ctx.ref holds them now: the same tables while nothing changed, read once after any change
  refresh: (ctx: Ctx) -> (any, any),
  -- whether the loop or window that started this tick still starts ticks; false for an emit that is no tick
  looping: (ctx: Ctx) -> boolean,
  -- logs text once per module, instance and text; the effect plays on
  warn: (ctx: Ctx, text: string) -> (),
  -- plays this emit alone on ctx.ref: a later emit while it plays ends at its own lock, silently,
  -- though panel modifiers on a reflected property already started for it before emit ran
  lock: (ctx: Ctx) -> (),
  -- where the effect runs: "edit" in Studio's editor, "client" or "server" in a running game
  context: () -> "edit" | "client" | "server",
  -- the folder every gui the effect makes goes in: StarterGui's in the editor, the local PlayerGui's on a client; refused on the server
  guiRoot: (ctx: Ctx) -> Folder,
  -- the screen's pixels as RGBA bytes and their size, shrunk to `width` when it is wider, shared by every capture
  -- asked for before one lands; yields
  capture: (ctx: Ctx, width: number?) -> (buffer, Vector2),
  -- each job handed to the function `kernel` returns, on threads of their own where the host has them; answers the
  -- results in the jobs' order. yields
  parallel: (ctx: Ctx, kernel: ModuleScript, jobs: { any }) -> { any },
  -- t of the way from a to b, for any value that blends
  lerp: <T>(a: T, b: T, t: number) -> T,
  -- colors blended the way eyes see them
  color: {
    -- t of the way from a to b, in Oklab
    blend: (a: Color3, b: Color3, t: number) -> Color3,
    -- a color as Oklab lightness and its two hues
    toOklab: (color: Color3) -> Vector3,
    -- an Oklab value back as a color, clamped into range
    fromOklab: (lab: Vector3) -> Color3,
  },
  -- random points in shapes
  shape: {
    -- a point in a box
    box: ShapeFunction,
    -- a point in a cylinder whose axis runs along the normal
    cylinder: ShapeFunction,
    -- a point in a sphere
    sphere: ShapeFunction,
    -- a point in a disc lying across the normal
    disc: ShapeFunction,
  },
  -- 3D paths
  bezier: {
    -- a path through 3n + 1 points, or 2 for a straight one
    new: (points: { vector }) -> Bezier,
  },
}

-- a custom effect module
export type Effect = {
  -- the facade version it is written against
  sdk_version: number,
  -- unique across every effect
  id: string,
  -- how the panel shows it, the built-ins the adder groups it with, under Custom when none,
  -- and the engine properties of its instance the panel mirrors like a built-in's
  display: {
    name: string,
    icon: string?,
    category: Category?,
    -- "all", or the names of the properties mirrored; none when absent
    reflect: ("all" | { string })?,
  },
  -- the selector an instance must match to play it
  classifier: string,
  -- a selector for the descendants it plays itself, so nothing else does
  components: string?,
  -- the panel's rows: param names and groups of them
  layout: { any }?,
  -- true when an Enabled loop may emit it
  constant: boolean?,
  -- the params, called once per load
  params: ((sdk: V1) -> Params)?,
  -- the effect's length in seconds
  duration: ((sdk: V1, attrs: any, props: any) -> number)?,
  -- plays the effect on ctx.ref
  emit: (sdk: V1, ctx: Ctx, attrs: any, props: any) -> (),
  -- makes ready what the next emit of ctx.ref would wait for, and shows nothing: a host calls it when the instance
  -- is about to be emitted where it stands, and may call it again and again
  prepare: ((sdk: V1, ctx: Ctx, attrs: any, props: any) -> ())?,
  -- called on the old version before a reload drops it
  unload: (() -> ())?,
  -- a new instance the classifier finds, unparented, made by the plugin's adder
  template: ((sdk: V1) -> Instance)?,
}

return nil
