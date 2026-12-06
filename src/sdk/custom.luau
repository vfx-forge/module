local lazy = require("@mod/lazy")
local logger = require("@mod/logger")
local registry = require("@mod/registry")

local load = require("@root/sdk/load")
local runtime = require("@srv/runtime")

type Entry = { path: string, author: any, module: any, unload: (() -> ())?, copy: boolean }

-- what each tagged module registered, by the key its watcher names it with
local entries: { [any]: Entry } = {}

-- copies whose id another module holds, each ready to take the id when it is
-- free again
local aside: { [any]: Entry } = {}

-- the loops play what is registered now; none runs before the runtime loads,
-- and it reads the registry as it starts
local function resync()
  if lazy.loaded("runtime") then
    runtime().enabled_effects.resync()
  end
end

local custom = {}

-- the attribute a VFX Forge export sets on its copy of a custom effect: the
-- copy steps aside, with no warning, for any other module claiming its id
custom.COPY = "VFXForgeCopy"

-- the unload load read off the module, never read off the author's table
-- again, whose metatable could otherwise run on the host's thread
local function unload(fn: (() -> ())?, path: string)
  if fn == nil then
    return
  end

  local ok, err = pcall(fn)

  if not ok then
    logger.warn(`{path}: unload failed: {tostring(err)}`)
  end
end

-- a version that ran its top level but was not registered is unloaded, unless
-- the very table is one that is registered, as a cached require answers
local function discard(author: any, path: string, fn: (() -> ())?)
  for _, entry in entries do
    if rawequal(entry.author, author) then
      return
    end
  end

  for _, entry in aside do
    if rawequal(entry.author, author) then
      return
    end
  end

  unload(fn, path)
end

local function holderOf(module: any): (any, Entry?)
  for key, entry in entries do
    if entry.module == module then
      return key, entry
    end
  end

  return nil, nil
end

local function copied(key: any): boolean
  return typeof(key) == "Instance" and key:GetAttribute(custom.COPY) == true
end

-- the id an author's table claims, read raw, since load has not yet checked
-- that it is a plain table
local function claimOf(author: any): string?
  const id = if type(author) == "table" then rawget(author, "id") else nil

  return if type(id) == "string" then id else nil
end

-- the first copy waiting on `id` takes it, now that nothing holds it
local function promote(id: string)
  if registry.get(id) ~= nil then
    return
  end

  for key, entry in aside do
    if entry.module.id ~= id or load.overlap(entry.module.classifier) ~= nil then
      continue
    end

    aside[key] = nil
    registry.register(entry.module, true)
    entries[key] = entry

    return
  end
end

-- registers what a tagged module returned under `key`, replacing what that key
-- registered before. answers whether it took and every reason it did not; a
-- refusal leaves the earlier version registered and unloads the refused one.
-- `alias` is the name the module's source ran under when that is not `path`,
-- as a plugin's hidden clone, which a failure it reports names as `path`.
-- a key marked custom.COPY whose id another module holds answers true with
-- nothing registered and waits aside, taking the id once it is free; any other
-- module claiming an id a copy holds takes it from the copy, which waits aside
-- in turn
function custom.add(key: any, author: any, path: string, alias: string?): (boolean, { string })
  const id = claimOf(author)
  const copy = copied(key)
  const previous = entries[key]
  const waiting = aside[key]
  const claimed = if id ~= nil then registry.get(id) else nil
  const except = {}

  if previous ~= nil then
    table.insert(except, previous.module)
  end

  local otherKey, other = nil, nil

  if claimed ~= nil and (previous == nil or claimed ~= previous.module) then
    otherKey, other = holderOf(claimed)
  end

  const yields = other ~= nil and copy
  const displaces = other ~= nil and not copy and (other :: Entry).copy

  -- a copy and the module it stands beside share a classifier by right
  if yields or displaces then
    table.insert(except, claimed)
  end

  const module, found, fn = load.assemble(author, path, except, alias)

  if module == nil then
    discard(author, path, fn)
    return false, found
  end

  const holder = registry.get(module.id)

  if holder ~= nil and (previous == nil or holder ~= previous.module) and not yields and not displaces then
    discard(author, path, fn)

    return false,
      {
        if other ~= nil
          then `the id {module.id} is already claimed by {other.path}`
          else `{module.id} is a built-in effect's id`,
      }
  end

  const entry = { path = path, author = author, module = module, unload = fn, copy = copy }

  aside[key] = nil

  if previous ~= nil then
    entries[key] = nil
    registry.unregister(previous.module)
  end

  if yields then
    aside[key] = entry
  else
    if displaces then
      entries[otherKey] = nil
      registry.unregister((other :: Entry).module)
      aside[otherKey] = other
    end

    registry.register(module, true)
    entries[key] = entry
  end

  if waiting ~= nil then
    discard(waiting.author, waiting.path, waiting.unload)
  end

  if previous ~= nil then
    unload(previous.unload, previous.path)

    if previous.module.id ~= module.id then
      promote(previous.module.id)
    end
  end

  resync()

  return true, found
end

-- what `key` registered is taken out and its unload called. emits already
-- playing it finish on the version they started with
function custom.remove(key: any)
  const entry = entries[key]
  const waiting = aside[key]

  if waiting ~= nil then
    aside[key] = nil
    discard(waiting.author, waiting.path, waiting.unload)
  end

  if entry == nil then
    return
  end

  entries[key] = nil
  registry.unregister(entry.module)
  unload(entry.unload, entry.path)
  promote(entry.module.id)
  resync()
end

function custom.clear()
  for key in aside do
    custom.remove(key)
  end

  for key in entries do
    custom.remove(key)
  end
end

-- a host's sentence added to every failure a custom effect reports, as the
-- plugin says what its sandbox refused. nil takes it away, and the game never
-- sets one, so there a failure reads as the engine wrote it
function custom.annotate(fn: ((message: string) -> string?)?)
  for _, facade in load.VERSIONS do
    facade.annotate(fn)
  end
end

-- the host that runs sdk.parallel's jobs on its own threads; nil takes it away, and the game never sets one, so there
-- the jobs run in turn on the effect's thread
function custom.parallel(fn: ((kernel: ModuleScript, jobs: { any }) -> { any })?)
  for _, facade in load.VERSIONS do
    facade.parallel(fn)
  end
end

-- every custom effect still playing ended now, letting go of what it held, as
-- when a host takes from custom effects what they could do when they started
function custom.kill()
  for _, facade in load.VERSIONS do
    facade.kill()
  end
end

-- the module `key` registered, or nil
function custom.get(key: any): any?
  local entry = entries[key]

  return if entry ~= nil then entry.module else nil
end

return custom
