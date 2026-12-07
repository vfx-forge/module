local lazy = require("@mod/lazy")
local logger = require("@mod/logger")
local registry = require("@mod/registry")

local load = require("@root/sdk/load")
local runtime = require("@srv/runtime")

type Entry = { path: string, author: any, module: any, unload: (() -> ())?, copy: boolean, warned: boolean? }

-- what each tagged module registered, by the key its watcher names it with
local entries: { [any]: Entry } = {}

-- copies whose id another module holds, each ready to take the id when it is
-- free again
local aside: { [any]: Entry } = {}

-- how many adds and removes each key has begun, so an add whose params
-- yielded can tell whether a later call on its key overtook it
local generations: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any

local function bump(key: any): number
  const generation = (generations[key] or 0) + 1

  generations[key] = generation

  return generation
end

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

-- each author table an add has in hand while its params may yield, counted,
-- since a cached require hands the same table to every add of its module
local loading: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any

-- a version that ran its top level but was not registered is unloaded, unless
-- the very table is one that is registered, or one another add still has in
-- hand, as a cached require answers: the last call standing unloads it
local function discard(author: any, path: string, fn: (() -> ())?)
  if loading[author] ~= nil then
    return
  end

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

-- the first copy waiting on `id` takes it, now that nothing holds it. a copy
-- whose classifier now shares a tag with another effect keeps waiting, said
-- once
local function promote(id: string)
  if registry.get(id) ~= nil then
    return
  end

  for key, entry in aside do
    if entry.module.id ~= id then
      continue
    end

    const overlap = load.overlap(entry.module.classifier)

    if overlap ~= nil then
      if not entry.warned then
        entry.warned = true
        logger.warn(`{entry.path} keeps waiting for the id {id}: {overlap}`)
      end

      continue
    end

    aside[key] = nil
    registry.register(entry.module, true)
    entries[key] = entry

    return
  end
end

type standing = {
  held: boolean,
  otherKey: any?,
  other: Entry?,
  yields: boolean,
  displaces: boolean,
  except: { any },
}

-- who holds `id` beside `key` and what a copy does about it, read as the
-- classifier is checked, after the author's params, which can yield, have run
local function standingOf(key: any, id: string?, copy: boolean): standing
  const previous = entries[key]
  const claimed = if id ~= nil then registry.get(id) else nil
  const except = {}

  if previous ~= nil then
    table.insert(except, previous.module)
  end

  -- held by a module other than the version this key replaces
  const held = claimed ~= nil and (previous == nil or claimed ~= previous.module)

  local otherKey, other = nil, nil

  if held then
    otherKey, other = holderOf(claimed)
  end

  const yields = other ~= nil and copy
  const displaces = other ~= nil and not copy and (other :: Entry).copy

  -- a copy and the module it stands beside share a classifier by right
  if yields or displaces then
    table.insert(except, claimed)
  end

  return {
    held = held,
    otherKey = otherKey,
    other = other,
    yields = yields,
    displaces = displaces,
    except = except,
  }
end

-- registers what a tagged module returned under `key`, replacing what that key
-- registered before. answers whether it took and every reason it did not; a
-- refusal leaves the earlier version registered and unloads the refused one.
-- `alias` is the name the module's source ran under when that is not `path`,
-- as a plugin's hidden clone, which a failure it reports names as `path`.
-- a key marked custom.COPY whose id another module holds answers true with
-- nothing registered and waits aside, taking the id once it is free; any other
-- module claiming an id a copy holds takes it from the copy, which waits aside
-- in turn. a call that a later add or remove of the same key overtook while
-- the author's params yielded answers false with no reason and true third,
-- registering nothing: the later call has the last word
function custom.add(key: any, author: any, path: string, alias: string?): (boolean, { string }, boolean?)
  const id = claimOf(author)
  const copy = copied(key)
  const generation = bump(key)

  local standing: standing? = nil

  -- read where the classifier is checked: nothing yields from there on, so
  -- what it finds still holds when the module goes in
  const held = type(author) == "table"

  if held then
    loading[author] = (loading[author] or 0) + 1
  end

  const assembled, module, found, fn = pcall(load.assemble, author, path, function()
    standing = standingOf(key, id, copy)

    return (standing :: standing).except
  end, alias)

  if held then
    const left = loading[author] - 1

    loading[author] = if left > 0 then left else nil
  end

  -- load never handed back its unload, so it is read raw: an add of the same
  -- table that was overtaken left the unload to this one
  if not assembled then
    const raw = if held then rawget(author, "unload") else nil

    discard(author, path, if type(raw) == "function" and debug.info(raw, "s") ~= "[C]" then raw else nil)
    error(module, 0)
  end

  if generations[key] ~= generation then
    discard(author, path, fn)

    return false, {}, true
  end

  if module == nil then
    discard(author, path, fn)
    return false, found
  end

  -- read now, since another key's promote or displace may have moved this
  -- key's version while the params ran
  const previous = entries[key]
  const waiting = aside[key]

  const now = standing :: standing
  const other = now.other

  if now.held and not now.yields and not now.displaces then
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

  if now.yields then
    aside[key] = entry
  else
    if now.displaces then
      entries[now.otherKey] = nil
      registry.unregister((other :: Entry).module)
      aside[now.otherKey] = other
    end

    registry.register(module, true)
    entries[key] = entry
  end

  if waiting ~= nil then
    discard(waiting.author, waiting.path, waiting.unload)
  end

  if previous ~= nil then
    discard(previous.author, previous.path, previous.unload)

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
  bump(key)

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
  discard(entry.author, entry.path, entry.unload)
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
