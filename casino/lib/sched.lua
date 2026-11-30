-- Small task scheduler: each task is a coroutine that sees every event.
-- Keep peripheral calls that wait (inventories) out of tasks that handle
-- touches or messages: events that arrive during the wait are lost to that task.
local Sched = {}

local tasks, current, stopped = {}, nil, false

function Sched.spawn(name, fn)
  local task = { name = name, co = coroutine.create(fn), fresh = true }
  tasks[#tasks + 1] = task
  os.queueEvent("casino_spawn") -- wakes the loop so the task starts
  return task
end

function Sched.kill(task) if task ~= current then task.dead = true end end
function Sched.stop() stopped = true; os.queueEvent("casino_spawn") end

local function step(task, ...)
  current = task
  local ok, filter = coroutine.resume(task.co, ...)
  current = nil
  if not ok then
    local msg = tostring(filter)
    if msg:find("^HALT:") then error(msg, 0) end
    error(("task %s: %s"):format(task.name, msg), 0)
  end
  task.filter = filter
  if coroutine.status(task.co) == "dead" then task.dead = true end
end

-- Run until Sched.stop() or until no tasks are left. Ctrl+T is ignored.
function Sched.run()
  stopped = false
  while not stopped do
    local i = 1
    while i <= #tasks do -- start new tasks, including ones they spawn
      local t = tasks[i]
      if t.fresh and not t.dead then t.fresh = false; step(t) end
      i = i + 1
    end
    local alive = {}
    for _, t in ipairs(tasks) do if not t.dead then alive[#alive + 1] = t end end
    tasks = alive
    if #tasks == 0 or stopped then break end
    local ev = table.pack(os.pullEventRaw())
    if ev[1] ~= "terminate" then
      for k = 1, #tasks do
        local t = tasks[k]
        if not t.dead and not t.fresh and (t.filter == nil or t.filter == ev[1]) then
          step(t, table.unpack(ev, 1, ev.n))
        end
      end
    end
  end
  tasks = {}
end

return Sched
