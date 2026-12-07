local containers = require("@srv/containers")

local workers = {}

-- the Actors a pool holds, and so the most jobs one sdk.parallel call takes: past 24 the plugin's pixel pool stopped
-- getting faster (measured on its sampler), and 32 leaves room on machines with more cores
workers.MAX = 32

-- a job's main chunk runs on the main thread as its clone is enabled, so the clones start a few a frame
local STARTS_PER_FRAME = 4
-- seconds the pool may take to come up, and a run to answer, before it fails
local READY_SECONDS = 5
local RUN_SECONDS = 5

type Pool = { folder: Folder, actors: { Actor }, ready: boolean }

local pool: Pool? = nil

local function alive(current: Pool?): boolean
  return current ~= nil and current.folder.Parent ~= nil
end

-- the pool's Actors under the runtime's container, each job run as `context`; a teardown that clears the container
-- takes them with it, and the next run starts them again
local function start(context: Enum.RunContext): Pool
  -- read here and not as the module loads: a Luau execution task requires the runtime with no script at all
  local template = script.Parent.worker
  local folder = Instance.new("Folder")

  folder.Name = "Workers"
  folder.Archivable = false

  local made: Pool = { folder = folder, actors = {}, ready = false }

  for i = 1, workers.MAX do
    local actor = template:Clone()
    local job = actor:FindFirstChild("job") :: Script

    actor.Name = `Worker{i}`
    actor.Archivable = false
    job.RunContext = context
    actor.Parent = folder
    table.insert(made.actors, actor)
  end

  folder.Parent = containers.root()
  pool = made

  for i, actor in made.actors do
    (actor:FindFirstChild("job") :: Script).Disabled = false

    if i % STARTS_PER_FRAME == 0 then
      task.wait()
    end
  end

  return made
end

local function ready(context: Enum.RunContext): Pool
  local current = pool

  if not alive(current) then
    current = start(context)
  end

  local waited = 0
  local held = current :: Pool

  while not held.ready do
    local pending = 0

    for _, actor in held.actors do
      if actor:GetAttribute("loaded") ~= true then
        pending += 1
      end
    end

    if pending == 0 then
      held.ready = true
      break
    end

    if waited >= READY_SECONDS then
      error("sdk.parallel's workers did not come up", 0)
    end

    waited += task.wait()
  end

  return held
end

-- each job to an Actor of the pool, then every answer in the jobs' order; yields the calling thread alone
function workers.run(kernel: ModuleScript, jobs: { any }, context: Enum.RunContext): { any }
  local held = ready(context)
  local results = SharedTable.new()
  local count = #jobs

  for slot, job in jobs do
    held.actors[(slot - 1) % #held.actors + 1]:SendMessage("kernel", results, slot, kernel, job)
  end

  local waited = 0

  while waited < RUN_SECONDS do
    local landed = 0

    for slot = 1, count do
      if results[slot] ~= nil then
        landed += 1
      end
    end

    if landed == count then
      break
    end

    waited += task.wait()
  end

  local out = table.create(count)

  for slot = 1, count do
    local answer = results[slot]

    if answer == nil then
      error(`sdk.parallel's job {slot} did not answer in {RUN_SECONDS} seconds`, 0)
    end

    if answer == false then
      error(`sdk.parallel's job {slot} failed: {results[`error{slot}`]}`, 0)
    end

    if results[`nil{slot}`] then
      out[slot] = nil
    elseif results[`buffer{slot}`] then
      out[slot] = buffer.fromstring(answer)
    else
      out[slot] = answer
    end
  end

  return out
end

return workers
