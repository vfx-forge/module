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
ForgeVFX = "zilibobi/forge-vfx@3.2.0"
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
