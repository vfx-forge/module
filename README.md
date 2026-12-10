![Banner](/forge-banner.png)

<div align="center">
  <a href="https://docs.zili.dev/forge/authoring/emit-module"><img alt="View Documentation" src="https://img.shields.io/badge/Documentation-View?style=for-the-badge&label=View&color=c4a7e7"></a>
  <a href="https://zili.dev/discord"><img alt="Join Discord" src="https://img.shields.io/discord/1401872327162986626?logo=discord&style=for-the-badge&color=c4a7e7&logoColor=ffffff&label=Join%20Discord"></a>
</div>

# Emit Module

This is the official repository for the emit module provided by the <a href="https://devforum.roblox.com/t/3867553">VFX Forge</a> Roblox plugin.

## License
The emit module is licensed under the [VFX Forge Developer License 2.0](https://viewport.lv/licenses/vfx-dl-2.0.txt), which allows its use in Roblox games, including commercially. Using it in a plugin needs written permission from Viewport SIA. That said, feel free to contribute and report bugs.

## Installation

#### Wally (Luau)

Add it under `[dependencies]` in your `wally.toml`:

```toml
ForgeVFX = "zilibobi/forge-vfx@3.5.0"
```

#### npm (TypeScript)

```sh
npm i @zilibobi/forge-vfx
```

#### Manual

Check the [releases page](https://github.com/vfx-forge/module/releases/latest) for prebuilt .rbxm files.

The model is named `forge-vfx`, matching the package name so package managers resolve it. A hyphen cannot be indexed with a dot, so either rename it after inserting or write `ReplicatedStorage["forge-vfx"]`. The Wally and npm paths are unaffected: both expose it under the name you import it as.

## Usage

The module needs to be initialized before emitting any effects.
After that it is also exposed inside `shared.vfx`.

```luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local vfx = require(ReplicatedStorage.ForgeVFX)

vfx.init()
vfx.emit(workspace.Effect)
```

A custom effect that needs time the engine will not give it on the frame of an emit, such as one that cuts the floor, can be told ahead: `vfx.prepare(workspace.Effect)` takes instances as `emit` does, has every effect under them with a `prepare` make its work ready where the instance stands, and plays nothing. It never yields and is safe to call again; call it once the place of the emit is known. An options table after the instances, as `emit` takes one, is accepted and not read. A sequence prepares its own world clips two seconds ahead.

An emit given a seed (`vfx.emit(workspace.Effect, { seed = 7 })`) takes every random value the module draws from it, so two emits with one seed play alike (a ParticleEmitter's own particles and a custom effect's own draws excepted).

## Sequences

A sequence made in the VFX Forge sequencer is exported as one model file. Put the export in ReplicatedStorage, init the module on each client, and play it there: the server tells every client to play (a RemoteEvent), and each client plays it for itself. `Play` errors on the server.

Everything in a sequence is laid out from one point, its origin. In Studio that is the root of the first rig in the sequencer (the model's PrimaryPart, else its HumanoidRootPart) where it stands before the sequence moves it. In game you pass `origin` (a CFrame, a Model, a BasePart or an Attachment, read once at `Play`), or leave it out to play from the first rig's model as it stands. Each rig is mapped by its name in the sequencer to the Model that plays it; the first rig with a track, given or loaded, drives the sequence at the track's time and speed, and without one the sequence runs on its own clock.

An ability, played from the character with no origin:

```luau
local sequence = vfx.sequence(ReplicatedStorage.Slash)
local track = character.Humanoid.Animator:LoadAnimation(slashAnimation)

sequence:Play({ rigs = { notk = { model = character, track = track } } })
track:Play()
```

Once the rig's animation is uploaded from the sequencer, the export carries its id (`animation_id` on the rig's group), and a rig entry with a `model` and no `track` has the sequence load that animation on the model, play it in step once, as the sequencer previews it, whatever the animation's own Loop flag, and stop it at the end. The first such rig drives the sequence as a given track does, and any other starts at its own start in the sequence. The model needs a Humanoid or an AnimationController with an Animator (one is added to a model that is no player's character); without one, or when the animation fails to load, it warns once and the rig follows the sequence's own clock. Another player's character is never loaded on, since that player's client plays its own animation and it replicates: the sequence follows that track when it is playing at `Play`, and otherwise the rig follows the sequence's own clock. A game that plays its own animation passes its `track`, or `animate = false` to play none.

```luau
sequence:Play({ rigs = { Attacker = { model = character } } })
```

A cutscene at a marker Part in the map, with two rigs:

```luau
local handle = vfx.sequence(ReplicatedStorage.Duel):Play({
	origin = workspace.Arena.StageMark,
	rigs = {
		hero = { model = hero, track = heroTrack },
		villain = { model = villain },
	},
})

handle:GetEventSignal("Clash"):Connect(function()
	-- the game's own reaction to the sequence's Clash event
end)

handle.Ended:Once(function()
	-- the cutscene is over
end)
```

A rig left out of `rigs` still places its world effects and keyed parts from where the sequence lays it out; only its followed effects, which need a model, are skipped. `handle:Stop()` ends the sequence as a stopped track does, and `handle:Clear()` also clears everything it is playing at once. At its end, or a Stop, what the sequence set going plays out: emitted effects run to their own end, held ones are switched off and fade, and each keyed part stays where its last key put it, switched off, until its particles have faded.

A sequence with a camera looks through it in game too. Inside the camera's span the client's `workspace.CurrentCamera` is made Scriptable and placed along the path baked at export, from the first rig's root where its keys have it at the span's first frame, with the path's field of view; a camera shake still lands on top. When the play leaves the span, ends or is stopped, the camera is handed back as it was: its `CameraType`, `CFrame` and `FieldOfView` are put back, and the game's camera scripts carry on from the player's own view. Pass `camera = false` to `Play` to leave the camera alone, as a game does when every client plays one player's move.

A followed effect is found again in the mapped model by its path of parts and attachments: an attachment the model lacks, such as one the artist added to the rig in Studio, is added to its part for the play where it sat on the rig and taken out after, while a missing part skips the effect with one warning.

An event's code from the sequencer is in the export's `Events` module and runs as written: at the event the signal fires first, then each of the event's code tabs on a thread of its own, so a tab that waits never holds the next. An error is warned with the event's name, its tab and the line in that tab. The code is yours to make work in the game: it runs on the client, its `script` is the `Events` module, and what it emits is not the handle's, so `Clear` leaves it.

### Movement

Each rig, and each keyed part's clone, moves the way the game picks for it: `movement` in its entry of `rigs`, or in `parts` by the keyed part's row name. `handle:SetMovement(rig, movement)` (the rig's name, or the Model mapped to it) and `handle:SetPartMovement(part, movement)` change it from the next frame.

- **`"auto"`** (the default) fits a cutscene. The model is put where the keys want it with `PivotTo`, on its spot from the origin, so a rig standing elsewhere at `Play` snaps there on the first frame. A rig with no keys is never moved, so a character it maps keeps its own place and facing (shift lock included), and a model the game spawns for it is placed by the game. It moves only what this client's write holds: the local player's own character, a model whose root is anchored, and the keyed parts' clones. Any other model (another player's character, an unanchored server NPC) is left to its owner. Effects are placed from the keys.
- **`"none"`** fits a dash the game drives with physics. The model is never moved, and its effects are placed from its live root: a world effect from where the root is when it fires, a keyed part from where it is at the part's first key. A keyed part's clone on `"none"` stays at its first key.
- **A Mover**, `function(model, target, frame, last)`, takes the move over. It is called each frame instead of moving the model (never for a rig with no keys), with `target` the pivot the keys want at `frame`, and `last` true on the first call at or past the last key: once a play, and once a lap on a looped track, which moves the rig along its keys again (a play stopped before then never makes it). The game applies it its own way, and effects are placed from the keys, as the game was handed the target. A Mover that throws is warned once, and its model is on `"none"` for the rest of the play.

A switch after the last key moves nothing, and a switch away from a Mover owes it no `last` call. A switch to `"auto"` or a Mover on a model the game moved away puts it back on the keyed path at that frame. Other clients see a replicated character about half a second behind its owner, so effects placed from the keys lead the body there.

A Mover driving an AlignPosition:

```luau
local align = character.HumanoidRootPart.AlignPosition

sequence:Play({
	rigs = {
		notk = {
			model = character,
			track = track,
			movement = function(model, target, frame, last)
				align.Position = target.Position
			end,
		},
	},
})
```

A knockback from where the target stands rather than where Studio laid it out: keep the first `target` and move by what the keys add to it.

```luau
local start = dummy:GetPivot()
local first = nil

vfx.sequence(ReplicatedStorage.Knockback):Play({
	rigs = {
		notk = { model = character, track = track },
		dummy = {
			model = dummy,
			movement = function(model, target)
				first = first or target
				model:PivotTo(start * first:ToObjectSpace(target))
			end,
		},
	},
})
```

`sequence:MovementKeys(rig)` gives a rig's keys as Studio animated them, for a game that moves the rig itself: each key's `time` in seconds from the sequence's start (a track's `TimePosition` there is that time less the rig's start), its `offset` from the rig's spot, and the `style` and `direction` of the easing toward the next key. It works on the server too. A physics dash:

```luau
local keys = sequence:MovementKeys("notk")
local first, last = keys[1], keys[#keys]
local handle = sequence:Play({
	rigs = { notk = { model = character, track = track, movement = "none" } },
})

-- the dash Studio animated: its distance and its time, from the keys
local velocity = Instance.new("LinearVelocity")
velocity.VectorVelocity = character:GetPivot():VectorToWorldSpace((last.offset.Position - first.offset.Position) / (last.time - first.time))
-- switched on at first.time, off at last.time, by the game's own dash code
```

A server that moves an NPC itself reads the same keys and tweens its pivot through `start * key.offset` at each `key.time` with the key's easing, `start` being the NPC's pivot when it begins, while every client plays with that rig on `"none"`.
