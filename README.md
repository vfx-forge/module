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
ForgeVFX = "zilibobi/forge-vfx@3.3.0"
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

An emit given a seed (`vfx.emit(workspace.Effect, { seed = 7 })`) takes every random value the module draws from it, so two emits with one seed play alike (a ParticleEmitter's own particles and a custom effect's own draws excepted).

## Sequences

A sequence made in the VFX Forge sequencer is exported as one model file. Put the export in ReplicatedStorage, init the module on each client, and play it there: the server tells every client to play (a RemoteEvent), and each client plays it for itself. `Play` errors on the server.

Everything in a sequence is laid out from one point, its origin. In Studio that is the root of the first rig in the sequencer (the model's PrimaryPart, else its HumanoidRootPart) where it stands before the sequence moves it. In game you pass `origin` (a CFrame, a Model, a BasePart or an Attachment, read once at `Play`), or leave it out to play from the first rig's model as it stands. Each rig is mapped by its name in the sequencer to the Model that plays it; the first rig given a `track` drives the sequence at the track's time and speed, and without one the sequence runs on its own clock.

An ability, played from the character with no origin:

```luau
local sequence = vfx.sequence(ReplicatedStorage.Slash)
local track = character.Humanoid.Animator:LoadAnimation(slashAnimation)

sequence:Play({ rigs = { notk = { model = character, track = track } } })
track:Play()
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

A rig left out of `rigs` still places its world effects and keyed parts from where the sequence lays it out; only its followed effects, which need a model, are skipped. `handle:Stop()` ends the sequence as a stopped track does, and `handle:Clear()` also clears everything it is playing at once.

An event's code from the sequencer is in the export's `Events` module and runs as written: at the event the signal fires first, then each of the event's code tabs on a thread of its own, so a tab that waits never holds the next. An error is warned with the event's name, its tab and the line in that tab. The code is yours to make work in the game: it runs on the client, its `script` is the `Events` module, and what it emits is not the handle's, so `Clear` leaves it.
