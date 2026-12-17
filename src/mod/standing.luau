local attr = require("@mod/attributes")

-- a constant run kept up across the ticks of its loop or window. `rows` are
-- the instance's attributes as the run started from them, `edited` is set
-- once one of them or a property changes, `displaced` once a newer run of
-- the same instance took over, and `stop` ends the run at once. `watching`
-- is the watch on the instance, which lasts as long as the run, and `run`
-- what the module keeps of what the run drives
export type Up = {
  token: any,
  obj: Instance,
  rows: { [string]: any },
  edited: boolean,
  displaced: boolean,
  stop: (() -> ())?,
  watching: { any },
  run: any?,
}

-- the runs of one module: by the token their ticks share, and by instance. a
-- token whose run another took over from holds DISPLACED, and sits in
-- `marks`, so its loop's later ticks leave the newer run be. `ticking`
-- answers whether a token's loop or window still starts ticks
export type Book = {
  tokens: { [any]: any },
  instances: { [Instance]: Up },
  marks: { [any]: true },
  ticking: (token: any) -> boolean,
}

const standing = {}

-- the mark of a displaced token: nothing of the token's, which a weak key
-- whose value reaches it would never let go
const DISPLACED = table.freeze({})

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

function standing.book(ticking: (token: any) -> boolean): Book
  return {
    tokens = setmetatable({}, { __mode = "k" }) :: any,
    instances = setmetatable({}, { __mode = "k" }) :: any,
    marks = setmetatable({}, { __mode = "k" }) :: any,
    ticking = ticking,
  }
end

-- every displaced token whose loop starts no more ticks, gone. it walks the
-- marks alone, so a book of many runs and no displaced one costs nothing
const function sweep(book: Book)
  for token in book.marks do
    if not book.ticking(token) then
      book.marks[token] = nil

      if book.tokens[token] == DISPLACED then
        book.tokens[token] = nil
      end
    end
  end
end

-- the run a tick of `token` starts on `obj`, nil when it starts none: its
-- own run is up and nothing was edited, or a newer run of `obj` took over
-- from it. a run started here takes over from the one `obj` has up, edited
-- or another loop's, which is stopped where it is. its watch lasts until
-- standing.down, which every run calls once it is over
function standing.claim(book: Book, token: any, obj: Instance): Up?
  const held = book.tokens[token]

  if held == DISPLACED or (held ~= nil and not (held :: Up).edited) then
    return nil
  end

  const before = book.instances[obj]

  if before ~= nil then
    before.displaced = before.token ~= token

    if before.displaced then
      book.tokens[before.token] = DISPLACED
      book.marks[before.token] = true
    end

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
    watching = {},
  }

  book.tokens[token] = up
  book.instances[obj] = up

  up.watching = standing.engine.watch(obj, function(name: string, attribute: boolean)
    if UNEDITED[name] then
      return
    end

    -- a default the read wrote back holds what the run started from
    if attribute and same(attr.raw(obj, name), up.rows[name]) then
      return
    end

    up.edited = true
  end)

  return up
end

-- the run is over: its watch goes, and so does its place in the book, but
-- for a displaced token's mark, which goes once its loop stops ticking
function standing.down(book: Book, up: Up)
  const watching = up.watching

  up.watching = {}

  for _, connection in watching do
    connection:Disconnect()
  end

  if book.tokens[up.token] == up then
    book.tokens[up.token] = nil
  end

  if book.instances[up.obj] == up then
    book.instances[up.obj] = nil
  end

  sweep(book)
end

return standing
