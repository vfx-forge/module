-- one of sdk.parallel's Actors in a running game (src/sdk/workers.luau), cloned, given a run context and enabled by
-- the runtime. the kernel is required in the serial phase, since require() fails once a thread is desynchronized;
-- the job runs in the parallel phase. the answer is `results[slot]`: a buffer as a string with
-- `results["buffer" .. slot]` set, a string, number or boolean as it is, or false with `results["error" .. slot]`
-- saying why
local actor = script:GetActor()

if not actor then
  error(`no actor found for {script:GetFullName()}`)
end

actor:BindToMessage("kernel", function(results: SharedTable, slot: number, kernel: ModuleScript, job: any)
  local ok, run = pcall(require, kernel)
  local answer: any = run

  if ok and type(run) ~= "function" then
    ok, answer = false, `the kernel {kernel.Name} must return a function, got {typeof(run)}`
  end

  if ok then
    task.desynchronize()
    ok, answer = pcall(run, job)
    task.synchronize()
  end

  if ok and type(answer) == "buffer" then
    results[`buffer{slot}`] = true
    results[slot] = buffer.tostring(answer)
  elseif ok and (type(answer) == "string" or type(answer) == "number" or type(answer) == "boolean") then
    results[slot] = answer
  elseif ok and answer == nil then
    results[`nil{slot}`] = true
    results[slot] = 0
  else
    results[`error{slot}`] = if ok
      then `a kernel answers a buffer, string, number or boolean, got {typeof(answer)}`
      else tostring(answer)
    results[slot] = false
  end
end)

-- published last, once the handler is bound: a message sent before the bind is dropped rather than queued
actor:SetAttribute("loaded", true)
