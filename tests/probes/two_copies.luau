-- run in a process of its own by api.spec: two copies of the index, as the
-- plugin loads its next version beside the one it unloads, and which api each
-- leaves in shared.vfx as they start and stop
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local serde = require("@lune/serde")
local _ = require("@tests/harness")

local registry = require("@mod/registry")

-- the global the index files its api in, which lune does not have
-- selene: allow(unscoped_variables)
shared = {}

-- the runtime's services stand in for themselves: lune has no engine to make
-- their folders in
for _, name in { "pool", "effects", "frame_store", "texture_loader", "enabled_effects" } do
  local service = require(`@srv/{name}`) :: any

  service.init = function() end
end

for _, teardown in { { "effects", "deinit" }, { "enabled_effects", "clear" }, { "mover", "clear" } } do
  local service = require(`@srv/{teardown[1]}`) :: any

  service[teardown[2]] = function() end
end

local older = require("@root") :: any

-- the second copy registers the built-ins again, as a copy loaded from another
-- folder does
registry.clear()

local env = setmetatable({
  require = function(name: string)
    return require(name)
  end,
}, { __index = getfenv(1) })

local newer = luau.load(fs.readFile("src/init.luau"), { debugName = "src/init.luau", environment = env })() :: any

older.init({ discover = false })
newer.init({ discover = false })

local started = shared.vfx == newer

older.deinit()

local left = shared.vfx == newer

newer.deinit()

print(serde.encode("json", { distinct = older ~= newer, started = started, left = left, cleared = shared.vfx == nil }))
