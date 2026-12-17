local attr = require("@mod/attributes")
local lifetime = require("@mod/lifetime")

-- a constant run kept up across the ticks of its loop or window. `rows` are
-- the instance's attributes as the run started from them, `edited` is set
-- once one of them or a property changes, `displaced` once a newer run of
-- the same instance took over, and `stop` ends the run at once
export type Up = {
  token: any,
  obj: Instance,
  rows: { [string]: any },
  edited: boolean,
  displaced: boolean,
  stop: (() -> ())?,
}

-- the runs of one module: by the token their ticks share, and by instance
export type Book = {
  tokens: { [any]: Up },
  instances: { [Instance]: Up },
}

const standing = {}

-- what changes with no row edited: the switch itself, and what moving,
-- naming or writing an instance unrecorded touches
const UNEDITED = { Enabled = true, Parent = true, Name = true, Archivable = true }

-- the seam a spec stands in for, since lune fires no instance signal: `fn`
-- for every property and attribute of `obj` that changes, by name
standing.engine = {
  watch = function(obj: Instance, fn: (name: string, attribute: boolean) -> ()): { any }
    return {
      obj.Changed:Connect(function(name: string)
        fn(name, false)
      end),
      obj.AttributeChanged:Connect(function(name: string)
        fn(name, true)
      end),
    }
  end,
}

const function same(a: any, b: any): boolean
  if typeof(a) == "buffer" and typeof(b) == "buffer" then
    return buffer.tostring(a) == buffer.tostring(b)
  end

  return a == b
end

function standing.book(): Book
  return {
    tokens = setmetatable({}, { __mode = "k" }) :: any,
    instances = setmetatable({}, { __mode = "k" }) :: any,
  }
end

-- the run a tick of `token` starts on `obj`, nil when it starts none: its
-- own run is up and nothing was edited, or a newer run of `obj` took over
-- from it. a run started here takes over from the one `obj` has up, edited
-- or another loop's, which is stopped where it is. the watch goes with `scope`
function standing.claim(book: Book, token: any, obj: Instance, scope: any): Up?
  const held = book.tokens[token]

  if held ~= nil and (held.displaced or not held.edited) then
    return nil
  end

  const before = book.instances[obj]

  if before ~= nil then
    before.displaced = before.token ~= token

    if before.stop ~= nil then
      before.stop()
    end
  end

  const up: Up = {
    token = token,
    obj = obj,
    rows = table.clone(attr.map(obj)),
    edited = false,
    displaced = false,
    stop = nil,
  }

  book.tokens[token] = up
  book.instances[obj] = up

  const connections = standing.engine.watch(obj, function(name: string, attribute: boolean)
    if UNEDITED[name] then
      return
    end

    -- a default the read wrote back holds what the run started from
    if attribute and same(attr.raw(obj, name), up.rows[name]) then
      return
    end

    up.edited = true
  end)

  lifetime.hold(scope, function()
    for _, connection in connections do
      connection:Disconnect()
    end
  end)

  return up
end

-- the run is over. a run another took over from keeps its token's place, so
-- that loop's later ticks leave the newer one be
function standing.down(book: Book, up: Up)
  if book.tokens[up.token] == up and not up.displaced then
    book.tokens[up.token] = nil
  end

  if book.instances[up.obj] == up then
    book.instances[up.obj] = nil
  end
end

return standing
