-- Background work as plain sequential Lua: a task is a coroutine, and
-- task.run(argv) yields until ranma.spawn's process exits. Nothing blocks
-- ranma; each resume is a callback well inside its 200 ms.
local M = {}

local function trim(s)
  return (s:gsub("%s+$", ""))
end

-- Run `fn` as a task; `done(ok, msg)` with what it returned, or false and
-- its error. `handle` (optional) is how it is cancelled: M.cancel(handle)
-- stops the process it is waiting on, and the task ends there with
-- done(false, "cancelled"), its coroutine never resumed again.
function M.start(fn, done, handle)
  handle = handle or {}
  local co = coroutine.create(fn)
  local step
  step = function(...)
    if handle.cancelled then return done(false, "cancelled") end
    local r = table.pack(coroutine.resume(co, ...))
    if not r[1] then return done(false, tostring(r[2])) end
    if coroutine.status(co) == "dead" then return done(r[2], r[3]) end
    local req = r[2]
    local ok, id = pcall(ranma.spawn, req.argv, {
      cwd = req.cwd,
      timeout = req.timeout or 120,
      on_line = req.on_line,
      on_exit = function(x)
        handle.proc = nil
        step(not x.error and x.code == 0, trim(x.stdout or ""), trim((x.error or "") .. (x.stderr or "")), x.code)
      end,
    })
    if ok then
      handle.proc = id
    else
      step(false, "", tostring(id))
    end
  end
  step()
end

-- Cancel a task started with this handle. Its process gets SIGTERM (its
-- whole group: a pipeline goes with it), and its exit ends the task.
function M.cancel(handle)
  handle.cancelled = true
  if handle.proc and ranma.kill then ranma.kill(handle.proc) end
end

-- Inside a task: run a process; returns ok, stdout, stderr (trimmed), and
-- the exit code. With `on_line`, stdout goes line by line to it instead.
function M.run(argv, cwd, timeout, on_line)
  return coroutine.yield({ argv = argv, cwd = cwd, timeout = timeout, on_line = on_line })
end

-- Run `worker(item)` as a task for each item, `limit` at a time;
-- `each(item, ok, msg)` as each ends, `all()` once they all have. (The
-- lists' fetches; plugins go through ops' queue, which can be cancelled.)
function M.pool(items, limit, worker, each, all)
  local n, started, finished, running = #items, 0, 0, 0
  if n == 0 then return all() end
  local fill
  fill = function()
    while running < limit and started < n do
      started = started + 1
      running = running + 1
      local item = items[started]
      M.start(function() return worker(item) end, function(ok, msg)
        running = running - 1
        finished = finished + 1
        each(item, ok, msg)
        if finished == n then all() else fill() end
      end)
    end
  end
  fill()
end

return M
