-- What hako does in the background: clone, fetch, update, restore, clean.
-- One run at a time, several plugins at once. While a run goes, each
-- plugin's task (state.tasks) carries what it is doing, how far, and the tail
-- of its output, and the screen draws it; ranma reloads at the end when what
-- loads has changed.
local util = require("hako.util")
local task = require("hako.task")
local lock = require("hako.lock")
local state = require("hako.state")

local M = {}

local TAIL = 6
local HISTORY_DAYS = 30

-- The screen, when it is open, redraws from state; it is required late
-- because it requires this module.
local function changed()
  local ok, screen = pcall(require, "hako.screen")
  if ok then screen.changed() end
end

local function store()
  return state.store
end

-- ---------------------------------------------------------------------------
-- What outlives a reload: update counts, failures, the update history.
-- ---------------------------------------------------------------------------

function M.updates()
  return store():get("updates") or {}
end

local function set_update(name, info)
  local all = M.updates()
  all[name] = info
  store():set("updates", all)
end

-- A failed task: { task = "pull", tail = { lines }, code = 1, cmd = "git ..." }.
function M.failures()
  return store():get("failures") or {}
end

local function set_failure(name, f)
  local all = M.failures()
  all[name] = f
  store():set("failures", all)
end

-- What updates brought, newest first: { name, from, to, time, commits }.
function M.history()
  return store():get("history") or {}
end

local function add_history(entry)
  local list = { entry }
  local cutoff = os.time() - HISTORY_DAYS * 86400
  for _, e in ipairs(M.history()) do
    if e.time >= cutoff and #list < 100 then list[#list + 1] = e end
  end
  store():set("history", list)
end

-- ---------------------------------------------------------------------------
-- Running things.
-- ---------------------------------------------------------------------------

local function quote_all(argv)
  local out = {}
  for i, a in ipairs(argv) do out[i] = util.quote(a) end
  return table.concat(out, " ")
end

-- A task's record for the screen: `t.task` is the word, `t.frac` how far.
local function begin(p, word)
  local t = { task = word, since = os.time(), tail = {} }
  state.tasks[p.name] = t
  changed()
  return t
end

local function remember_line(t, line)
  line = line:gsub("%s+$", "")
  if line == "" then return end
  -- git rewrites one line as it counts; keep only its latest state.
  local head = line:match("^([^:]+):")
  local last = t.tail[#t.tail]
  if head and last and last:match("^([^:]+):") == head then
    t.tail[#t.tail] = line
  else
    t.tail[#t.tail + 1] = line
    if #t.tail > TAIL then table.remove(t.tail, 1) end
  end
  local pct = line:match("Receiving objects:%s+(%d+)%%") or line:match("Resolving deltas:%s+(%d+)%%")
  if pct then
    -- Receiving is most of the wait; resolving is the last stretch.
    local f = tonumber(pct) / 100
    t.frac = line:find("Resolving") and (0.9 + f * 0.1) or (f * 0.9)
  end
  changed()
end

-- Run a command and keep its output's tail in the task, as git prints it:
-- progress counters come on stderr, rewritten with \r. The exit status is
-- git's (pipefail), not tr's.
local function watched(t, argv, cwd, timeout)
  local cmd = "set -o pipefail; " .. quote_all(argv) .. " 2>&1 | tr '\\r' '\\n'"
  local ok, _, err, code = task.run({ "bash", "-c", cmd }, cwd, timeout, function(line) remember_line(t, line) end)
  return ok, err, code
end

local function failure(t, word, argv, code, err)
  local tail = {}
  for _, l in ipairs(t.tail) do tail[#tail + 1] = l end
  if err and err ~= "" and #tail == 0 then tail[1] = util.first_line(err) end
  return { task = word, tail = tail, code = code, cmd = argv and table.concat(argv, " ") or nil }
end

local function git(p, ...)
  return task.run({ "git", "-C", p.path, ... })
end

-- Where a plugin's checkout is, for the lockfile. Inside a task.
local function locate(p)
  local ok, commit = git(p, "rev-parse", "HEAD")
  if not ok then return nil end
  local on_branch, branch = git(p, "symbolic-ref", "--short", "-q", "HEAD")
  return { commit = commit, branch = on_branch and branch or nil, tag = p.tag }
end

local function relock(found)
  for name, entry in pairs(found) do state.lock[name] = entry end
  -- Only what the specs declare stays locked.
  for name in pairs(state.lock) do
    local p = state.by_name[name]
    if not (p and p.managed and p.wanted) then state.lock[name] = nil end
  end
  local ok, err = lock.write(state.lockfile, state.lock)
  if not ok then ranma.toast("hako: cannot write " .. util.tilde(state.lockfile) .. ": " .. tostring(err), { urgent = true }) end
end

local function build(p)
  if not p.build then return true end
  local t = begin(p, "build")
  if type(p.build) == "function" then
    local ok, err = pcall(p.build, p)
    if ok then return true end
    t.tail = { tostring(err) }
    return false, failure(t, "build", nil, nil, tostring(err))
  end
  t.tail = { "$ " .. p.build }
  local ok, err, code = watched(t, { "sh", "-c", p.build }, p.path, 600)
  if ok then return true end
  return false, failure(t, "build", { p.build }, code, err)
end

-- The commit a fresh clone should sit at: the spec's pin, else the lock's.
local function target(p)
  if p.commit then return p.commit, true end
  if p.tag then return "tags/" .. p.tag, true end
  local e = state.lock[p.name]
  if e and e.commit and (not p.branch or e.branch == p.branch) then return e.commit, false end
  return nil
end

-- Where a clone is made before it is a plugin: a reload kills every job the
-- old configuration started, and a half-made clone under the plugin's own
-- name would load as if installed. Renamed into place only when done.
-- This server's own: every ranma server (one per terminal) runs hako, and
-- they share its store, so two of them can install one plugin at once. With
-- one part dir between them, the second clone found the first's ("already
-- exists") or git tripped over its refs. A token per Lua state keeps them
-- apart; whichever lands first wins, and the other counts that as done.
local TOKEN = string.format("%x", math.random(0, 0x7fffffff))

local function part_dir(p)
  return state.root .. "/.part-" .. p.name .. "." .. TOKEN
end

local function landed(p)
  return util.is_dir(p.path) and util.git_head(p.path) ~= nil
end

-- `install = true` means once: after a plugin has landed, hako never installs
-- it by itself again, so deleting it (x on the screen) is a choice that
-- sticks. Kept in the store, which is per machine and on disk: dotfiles
-- shared between machines do not carry one machine's choice to another.
local function once()
  return store():get("installed_once") or {}
end

local function mark_once(p)
  if not (p.install and landed(p)) then return end
  local all = once()
  if all[p.name] then return end
  all[p.name] = true
  store():set("installed_once", all)
end

local function install_one(p)
  -- Another server installed it while this one was asked to.
  if landed(p) then return true, { lock = locate(p), changed = true, result = { "✓ cloned", "normal" } } end
  local t = begin(p, "clone")
  -- The plugin as it is while being made: everything runs in the part dir.
  local q = setmetatable({ path = part_dir(p) }, { __index = p })
  task.run({ "rm", "-rf", "--", q.path })
  local argv = { "git", "clone", "--progress", "--filter=blob:none" }
  if p.branch then
    argv[#argv + 1] = "--branch"
    argv[#argv + 1] = p.branch
  end
  argv[#argv + 1] = p.url
  argv[#argv + 1] = q.path
  local ok, err, code = watched(t, argv)
  if not ok then return false, failure(t, "clone", argv, code, err) end
  local at, detached = target(p)
  if at then
    t.task, t.frac = "checkout", nil
    if detached then
      ok, _, err = git(q, "checkout", "--quiet", at)
    else
      ok, _, err = git(q, "reset", "--hard", "--quiet", at)
    end
    if not ok then return false, failure(t, "checkout", nil, nil, err) end
  end
  local built, f = build(q)
  if not built then return false, f end
  local moved, why = os.rename(q.path, p.path)
  if not moved then
    if landed(p) then
      -- Another server's clone got there first: the same plugin, done.
      task.run({ "rm", "-rf", "--", q.path })
    else
      return false, failure(t, "clone", nil, nil, "could not move it into place: " .. tostring(why))
    end
  end
  return true, { lock = locate(p), changed = true, result = { "✓ cloned", "normal" } }
end

-- How far behind its target a plugin is: fetches first. Inside a task.
local function check_one(p)
  local t = begin(p, "fetch")
  local argv = { "git", "-C", p.path, "fetch", "--progress", "--tags", "--force", "origin" }
  local ok, err, code = watched(t, argv)
  if not ok then return false, failure(t, "fetch", argv, code, err) end
  if p.commit then
    set_update(p.name, nil)
    return true, { n = 0, pinned = true }
  end
  local ref = p.tag and ("refs/tags/" .. p.tag) or "@{upstream}"
  local good, count = git(p, "rev-list", "--count", "HEAD.." .. ref)
  if not good then
    -- A detached checkout has no upstream: compare with the remote's head.
    ref = "origin/HEAD"
    good, count, err = git(p, "rev-list", "--count", "HEAD.." .. ref)
    if not good then return false, failure(t, "fetch", nil, nil, err) end
  end
  local n = tonumber(count) or 0
  local log = {}
  if n > 0 then
    local _, out = git(p, "log", "--format=%h %s", "-n", "30", "HEAD.." .. ref)
    for line in out:gmatch("[^\n]+") do log[#log + 1] = line end
  end
  local _, tip = git(p, "rev-parse", ref)
  local info = { n = n, log = log, ref = ref, tip = tip, pinned = p.pin or false }
  set_update(p.name, n > 0 and info or nil)
  return true, info
end

-- The commits between two points, with the files each touched.
local function commits_between(p, from, to)
  local ok, out = git(p, "log", "--format=%x1e%h%x09%ct%x09%an%x09%s", "--numstat", from .. ".." .. to)
  local list = {}
  if not ok then return list end
  for rec in out:gmatch("\30([^\30]*)") do
    local head, rest = rec:match("^([^\n]*)\n?(.*)$")
    local hash, time, author, subject = head:match("^(%S+)\t(%d+)\t([^\t]*)\t(.*)$")
    if hash then
      local files = {}
      for add, del, path in (rest or ""):gmatch("(%S+)\t(%S+)\t([^\n]+)") do
        files[#files + 1] = { path = path, add = add, del = del }
      end
      list[#list + 1] = { hash = hash, time = tonumber(time), author = author, subject = subject, files = files }
    end
  end
  return list
end

-- Updates a reload may stop: ranma watches every plugin directory and
-- reloads when one changes, which a fast-forward does before this run can
-- lock it (or build it). The next load finishes them (M.after_load).
local function landing(name, v)
  local all = store():get("landing") or {}
  all[name] = v
  store():set("landing", all)
end

-- Whether a failed fast-forward was upstream's history moving under the
-- checkout: HEAD is no ancestor of the target, and nothing in the files was
-- changed. Inside a task.
local function moved_under(p, ref)
  if git(p, "merge-base", "--is-ancestor", "HEAD", ref) then return false end
  local ok, out = git(p, "status", "--porcelain")
  return ok and out == ""
end

local function update_one(p)
  if p.commit then return true, { result = { "– skipped", "dim" } } end
  local ok, info = check_one(p)
  if not ok then return false, info end
  if p.pin then return true, { result = { "– skipped", "dim" } } end
  if info.n == 0 then return true, { lock = locate(p), result = { "✓ same", "dim" } } end
  local _, from = git(p, "rev-parse", "HEAD")
  local t = begin(p, "pull")
  local argv, err, code
  if p.tag then
    argv = { "git", "-C", p.path, "checkout", "--quiet", info.ref }
  else
    argv = { "git", "-C", p.path, "merge", "--ff-only", "--quiet", info.ref }
  end
  t.tail = { "$ " .. table.concat(argv, " ", 3) }
  landing(p.name, { from = from, build = p.build ~= nil })
  ok, err, code = watched(t, argv)
  local rewritten = false
  if not ok and not p.tag and moved_under(p, info.ref) then
    -- Upstream's history was rewritten (a name taken out of every commit,
    -- and force-pushed): no fast-forward reaches it. The clone is hako's,
    -- only ever moved by hako, so it goes to upstream; the reflog keeps
    -- where it was. One with edits in its files is someone's work: left.
    argv = { "git", "-C", p.path, "reset", "--hard", "--quiet", info.ref }
    t.tail[#t.tail + 1] = "$ " .. table.concat(argv, " ", 3)
    ok, err, code = watched(t, argv)
    rewritten = ok
  end
  if not ok then
    landing(p.name, nil)
    return false, failure(t, "pull", argv, code, err)
  end
  local built, f = build(p)
  landing(p.name, nil)
  if not built then return false, f end
  set_update(p.name, nil)
  local _, to = git(p, "rev-parse", "HEAD")
  add_history({ name = p.name, from = from, to = to, time = os.time(), commits = commits_between(p, from, to) })
  local result = rewritten and { "✓ rewritten", "normal" } or { "✓ +" .. info.n, "normal" }
  return true, { lock = locate(p), changed = true, result = result }
end

local function restore_one(p)
  local e = state.lock[p.name]
  if not (e and e.commit) then return true, { result = { "– not locked", "dim" } } end
  local ok, now = git(p, "rev-parse", "HEAD")
  if ok and now == e.commit then return true, { result = { "✓ same", "dim" } } end
  local t = begin(p, "restore")
  local err
  if not git(p, "cat-file", "-e", e.commit .. "^{commit}") then
    local argv = { "git", "-C", p.path, "fetch", "--progress", "origin" }
    t.task = "fetch"
    local code
    ok, err, code = watched(t, argv)
    if not ok then return false, failure(t, "fetch", argv, code, err) end
  end
  if p.commit or p.tag then
    ok, _, err = git(p, "checkout", "--quiet", e.commit)
  else
    ok, _, err = git(p, "reset", "--hard", "--quiet", e.commit)
  end
  if not ok then return false, failure(t, "restore", nil, nil, err) end
  return true, { changed = true, result = { "✓ " .. e.commit:sub(1, 7), "normal" } }
end

local function sync_one(p)
  if not p.installed then return install_one(p) end
  return update_one(p)
end


-- ---------------------------------------------------------------------------
-- The queue. Every operation is a job for one plugin; up to
-- hako.concurrency run at once, across any mix of operations, and never two
-- on one plugin (the second waits). A key starts its jobs at once, whatever
-- is already going. While the queue has work hako holds ranma's reloads (its
-- own writes into plugin folders would set one off per plugin), and reloads
-- once when it empties, if anything that loads changed. doc/DESIGN.md, "One
-- queue".
-- ---------------------------------------------------------------------------

-- What the last run did, for the screen: kept in the store, since the
-- reload at its end starts this Lua over. { done, failed, cancelled, secs,
-- at, reloaded }.
function M.last_run()
  return store():get("last_run")
end

function M.forget_last_run()
  store():set("last_run", nil)
end

-- How each plugin's last job ended, { text, role }, as the screen shows it in
-- the row's value. Also in the store: a run's outcomes must still be on its
-- rows after the reload it ends with. The screen forgets them when the user
-- closes it.
function M.results()
  return store():get("results") or {}
end

local function set_result(name, r)
  local all = M.results()
  all[name] = r
  store():set("results", all)
end

function M.forget_results()
  store():set("results", nil)
end

local function has(cap)
  return ranma.has ~= nil and ranma.has(cap)
end

-- Holding ranma's reloads: a ranma without hold_reload reloads as each
-- plugin lands, and the queue's jobs a reload stops are taken up again on
-- the next load (pending, queued and landing, below).
local function hold()
  if state.held or not has("hold_reload") then return end
  ranma.hold_reload("hako")
  state.held = true
end

local function release()
  if not state.held then return end
  state.held = false
  ranma.release_reload("hako")
end

local function reload()
  local ok, screen = pcall(require, "hako.screen")
  if ok then screen.before_reload() end
  -- A reload asked for goes at once, and lets go of every hold.
  state.held = false
  ranma.action("reload_config")
end

function M.running()
  return state.run
end

-- The job a plugin has, running or waiting: the screen draws it.
function M.job(name)
  local waiting
  for _, j in ipairs(state.queue) do
    if j.name == name then
      if j.status ~= "queued" then return j end
      waiting = waiting or j
    end
  end
  return waiting
end

-- How many jobs are running, cancelling and waiting.
function M.counts()
  local c = { running = 0, cancelling = 0, queued = 0 }
  for _, j in ipairs(state.queue) do c[j.status] = c[j.status] + 1 end
  return c
end

local function limit()
  return ranma.get("hako.concurrency") or 4
end

local pump

local function remove_job(j)
  for i, x in ipairs(state.queue) do
    if x == j then
      table.remove(state.queue, i)
      return
    end
  end
end

-- A batch is what one call asked for: its summary runs when its last job
-- has ended, however the queue went meanwhile.
local function batch_ended(b)
  if b.summary then return b.summary(b.failed, b.notes) end
  local ok, screen = pcall(require, "hako.screen")
  local open = ok and screen.is_open()
  if open or b.quiet then return end
  if #b.failed > 0 then
    ranma.toast("hako: " .. b.op .. " failed for " .. table.concat(b.failed, ", "), { urgent = true })
  else
    ranma.toast("hako: " .. b.op .. ": " .. (b.changed > 0 and (b.changed .. " changed") or "nothing changed"))
  end
end

local function job_left(j)
  local b = j.batch
  b.left = b.left - 1
  if b.left == 0 then batch_ended(b) end
end

-- The queue is empty: reload once if anything that loads changed, else let
-- go of the hold (a reload it held, a spec file written, goes then).
local function finish()
  local run = state.run
  state.run = nil
  local last = {
    done = run.done, failed = run.failed, cancelled = run.cancelled,
    secs = os.time() - run.started, at = os.time(), reloaded = run.changed > 0,
  }
  store():set("last_run", last)
  changed()
  if run.changed > 0 then return reload() end
  release()
end

-- What a cancelled job leaves is put right: a clone's part directory goes,
-- an update that had moved the checkout is locked where it landed, and a git
-- stopped mid-write leaves no lock behind it.
local function after_cancel(j)
  local p = j.p
  set_result(j.name, { "– cancelled", "dim" })
  M.set_pending(j.name, nil)
  local q = store():get("queued") or {}
  q[j.name] = nil
  store():set("queued", q)
  if j.op == "delete" then return end
  if j.part then
    ranma.spawn({ "rm", "-rf", "--", j.part }, { timeout = 60 })
  end
  if p.path and util.is_dir(p.path .. "/.git") then
    ranma.spawn({ "rm", "-f", "--", p.path .. "/.git/index.lock" }, { timeout = 10 })
  end
  local landing = store():get("landing") or {}
  if landing[j.name] then
    landing[j.name] = nil
    store():set("landing", landing)
    local commit, branch = util.git_head(p.path)
    if commit then M.relock({ [j.name] = { commit = commit, branch = branch, tag = p.tag } }) end
  end
end

-- A job ended: say how, lock what landed, and start what waits.
local function settle(j, ok, res)
  remove_job(j)
  state.tasks[j.name] = nil
  local run = state.run
  local r = type(res) == "table" and res or {}
  if j.handle.cancelled then
    run.cancelled = run.cancelled + 1
    after_cancel(j)
  elseif ok then
    run.done = run.done + 1
    set_failure(j.name, nil)
    -- Locked as each one lands, not at the end: a reload may stop the
    -- queue before it ends, and what landed must be in the lock all the same.
    if r.lock then M.relock({ [j.name] = r.lock }) end
    if r.changed then
      run.changed = run.changed + 1
      j.batch.changed = j.batch.changed + 1
    end
    if r.n and r.n > 0 then j.batch.notes[#j.batch.notes + 1] = j.name end
    if r.result then set_result(j.name, r.result) end
  else
    run.failed = run.failed + 1
    j.batch.failed[#j.batch.failed + 1] = j.name
    if type(res) ~= "table" then r = { task = j.op, tail = { tostring(res) } } end
    set_failure(j.name, r)
    set_result(j.name, { "✗ " .. (r.task or j.op), "urgent" })
  end
  job_left(j)
  changed()
  pump()
end

local function start(j)
  j.status = "running"
  task.start(function() return j.worker(j.p, j) end, function(ok, res) settle(j, ok, res) end, j.handle)
end

-- Start what may start. A job that ends at once (nothing to do) settles
-- inside start(), which pumps again: that pump is folded into this one.
local pumping, again = false, false
function pump()
  if pumping then
    again = true
    return
  end
  pumping = true
  repeat
    again = false
    local running, busy, go = 0, {}, {}
    for _, j in ipairs(state.queue) do
      if j.status ~= "queued" then
        running = running + 1
        busy[j.name] = true
      end
    end
    for _, j in ipairs(state.queue) do
      if running >= limit() then break end
      if j.status == "queued" and not busy[j.name] then
        busy[j.name] = true
        running = running + 1
        go[#go + 1] = j
      end
    end
    for _, j in ipairs(go) do start(j) end
  until not again
  pumping = false
  if #state.queue == 0 and state.run then finish() end
end

-- Queue `worker` over `plugins`. opts: quiet, summary(failed, notes) once
-- they have all ended. A plugin already waiting for the same operation is
-- not queued twice.
local function enqueue(op, plugins, worker, opts)
  opts = opts or {}
  local list = {}
  for _, p in ipairs(plugins) do
    local twice = false
    for _, j in ipairs(state.queue) do
      if j.name == p.name and j.op == op and j.status == "queued" then twice = true end
    end
    if not twice then list[#list + 1] = p end
  end
  if #list == 0 then
    if not opts.quiet and #plugins == 0 then ranma.toast("hako: " .. op .. ": nothing to do") end
    if opts.summary then opts.summary({}, {}) end
    if not state.run then release() end
    return
  end
  hold()
  if not state.run then
    state.run = { op = op, started = os.time(), done = 0, failed = 0, cancelled = 0, dropped = 0, changed = 0 }
    store():set("last_run", nil)
  end
  local b = { op = op, left = #list, failed = {}, notes = {}, changed = 0, quiet = opts.quiet, summary = opts.summary }
  for _, p in ipairs(list) do
    set_result(p.name, nil)
    state.queue[#state.queue + 1] = { name = p.name, op = op, p = p, worker = worker, batch = b, status = "queued", handle = {} }
  end
  changed()
  pump()
end

-- c: cancel a plugin's jobs. One waiting is dropped at once; one running is
-- stopped, and says cancelling until its process has gone.
function M.cancel(name)
  local hit = false
  for i = #state.queue, 1, -1 do
    local j = state.queue[i]
    if j.name == name then
      hit = true
      if j.status == "queued" then
        table.remove(state.queue, i)
        state.run.dropped = state.run.dropped + 1
        set_result(j.name, { "– cancelled", "dim" })
        M.set_pending(j.name, nil)
        job_left(j)
      elseif j.status == "running" then
        j.status = "cancelling"
        task.cancel(j.handle)
      end
    end
  end
  if hit then
    changed()
    pump()
  end
  return hit
end

-- C: cancel the run, everything waiting first so nothing starts in the
-- room a stopped job leaves.
function M.cancel_all()
  local names, seen = {}, {}
  for _, j in ipairs(state.queue) do
    if not seen[j.name] then
      seen[j.name] = true
      names[#names + 1] = j.name
    end
  end
  for i = #state.queue, 1, -1 do
    local j = state.queue[i]
    if j.status == "queued" then M.cancel(j.name) end
  end
  for _, n in ipairs(names) do M.cancel(n) end
  return #names > 0
end

-- ---------------------------------------------------------------------------
-- The operations.
-- ---------------------------------------------------------------------------

local function managed(name)
  local out = {}
  local set
  if type(name) == "table" then
    set = {}
    for k, v in pairs(name) do
      if type(k) == "number" and type(v) == "string" then set[v] = true
      elseif type(k) == "string" and v then set[k] = true end
    end
  elseif type(name) == "string" and name:find("%s") then
    set = {}
    for n in name:gmatch("%S+") do set[n] = true end
  end
  for _, p in ipairs(state.plugins) do
    if p.managed and p.wanted then
      if set then
        if set[p.name] then out[#out + 1] = p end
      elseif name == nil or p.name == name then
        out[#out + 1] = p
      end
    end
  end
  return out
end

-- Installs someone asked for and that have not finished: a reload stops a
-- run, and the next load picks these up again.
local function pending()
  return store():get("pending") or {}
end

function M.set_pending(name, on)
  local all = pending()
  all[name] = on or nil
  store():set("pending", all)
end

local function install_worker(p, j)
  j.part = part_dir(p)
  local ok, res = install_one(p)
  if ok then
    M.set_pending(p.name, nil)
    mark_once(p)
  end
  return ok, res
end

-- Install `plugins` (specs, as add makes them, or declared ones). Each is
-- remembered as asked for until it lands, so a reload that stops it does
-- not lose it; hako's own installs (install = true) are not (`auto`): one
-- whose clone fails waits its hour.
local function install_list(list, opts, auto)
  if not auto then
    for _, p in ipairs(list) do M.set_pending(p.name, true) end
  end
  enqueue("install", list, install_worker, opts)
end

function M.install(name, opts)
  local missing = {}
  for _, p in ipairs(managed(name)) do
    if not p.installed then missing[#missing + 1] = p end
  end
  install_list(missing, opts)
end

-- Updates someone asked for and that have not finished. A ranma without
-- hold_reload reloads the moment a plugin's files change, so the first
-- update to land stops the queue and the plugins still waiting in it were
-- never fetched. The next load takes them up again (M.after_load).
local function queued()
  return store():get("queued") or {}
end

local function set_queued(name, on)
  local all = queued()
  all[name] = on or nil
  store():set("queued", all)
end

local function update_list(list, opts)
  local all = queued()
  for _, p in ipairs(list) do all[p.name] = true end
  store():set("queued", all)
  enqueue("update", list, function(p)
    local ok, res = update_one(p)
    set_queued(p.name, nil)
    return ok, res
  end, opts)
end

function M.update(name, opts)
  local list = {}
  for _, p in ipairs(managed(name)) do
    if p.installed then list[#list + 1] = p end
  end
  update_list(list, opts)
end

-- The toast for a check: once per new commits, naming the key that opens
-- the screen.
local function check_summary(quiet)
  return function(failed, notes)
    local fresh = {}
    local seen = store():get("toasted") or {}
    local ups = M.updates()
    for _, name in ipairs(notes) do
      local tip = ups[name] and ups[name].tip
      if tip and seen[name] ~= tip then
        fresh[#fresh + 1] = name
        seen[name] = tip
      end
    end
    store():set("toasted", seen)
    local open = require("hako.screen").is_open()
    if #fresh > 0 and not open and (not quiet or ranma.get("hako.notify")) then
      local names = {}
      for i, n in ipairs(fresh) do names[i] = require("hako.spec").main_of(n) end
      local list = #names == 1 and names[1]
        or (table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names])
      local key = require("hako.screen").key_name()
      ranma.toast(#fresh .. (#fresh == 1 and " plugin has" or " plugins have") .. " updates: " .. list .. ".\n"
        .. (key and (key .. " shows them; ") or "hako shows them; ") .. "checked " .. os.date("%H:%M"))
    elseif not quiet and not open then
      if #failed > 0 then
        ranma.toast("hako: check failed for " .. table.concat(failed, ", "), { urgent = true })
      elseif #notes == 0 then
        ranma.toast("hako: everything is up to date")
      end
    end
  end
end

function M.check(name, quiet)
  local list = {}
  for _, p in ipairs(managed(name)) do
    if p.installed then list[#list + 1] = p end
  end
  store():set("checked_at", os.time())
  enqueue("check", list, function(p)
    local ok, info = check_one(p)
    if ok and type(info) == "table" then
      info.result = info.n > 0 and { "↑ " .. info.n, "accent" } or { "✓ same", "dim" }
    end
    return ok, info
  end, { quiet = quiet, summary = check_summary(quiet) })
end

function M.restore(name)
  local list = {}
  for _, p in ipairs(managed(name)) do
    if p.installed then list[#list + 1] = p end
  end
  enqueue("restore", list, restore_one)
end

-- Run a plugin's build again.
function M.rebuild(name)
  local p = state.by_name[name or ""]
  if not (p and p.installed) then return end
  enqueue("build", { p }, function(q)
    local ok, f = build(q)
    if not ok then return false, f end
    return true, { changed = true, result = { "✓ built", "normal" } }
  end)
end

-- Install what is missing and update the rest; strays are the screen's to
-- ask about before (`clean = true` deletes them too).
function M.sync(clean)
  if clean then M.delete(M.cleanable()) end
  local missing, installed = {}, {}
  for _, p in ipairs(managed()) do
    if p.installed then installed[#installed + 1] = p else missing[#missing + 1] = p end
  end
  install_list(missing, { quiet = true })
  update_list(installed)
end

-- ---------------------------------------------------------------------------
-- Deleting: only ever after an ask.
-- ---------------------------------------------------------------------------

-- Directories under hako's root that no spec wants (hako itself excepted).
function M.cleanable()
  local out = {}
  for _, name in ipairs(util.ls(state.root)) do
    local path = state.root .. "/" .. name
    local p = state.by_name[name]
    -- A clone being made (or left by a run a reload stopped) is hako's own.
    if name:sub(1, 1) == "." then p = { managed = true, wanted = true } end
    local wanted = p and p.managed and p.wanted
    if not wanted and path ~= state.self and util.is_dir(path) then out[#out + 1] = { name = name, path = path } end
  end
  return out
end

-- Delete `items` ({ name, path }), each a job of its own. `loads` says that
-- what goes was loaded, so the queue reloads after.
function M.delete(items, opts)
  opts = opts or {}
  enqueue("delete", items, function(it)
    local t = begin(it, "delete")
    t.tail = { "$ rm -rf " .. util.tilde(it.path) }
    local ok, _, err = task.run({ "rm", "-rf", "--", it.path }, nil, 60)
    if not ok then return false, failure(t, "delete", nil, nil, err) end
    return true, { changed = opts.loads or false, result = { "✓ deleted", "dim" } }
  end, { quiet = true, summary = opts.summary })
end

-- Delete the strays: all of them, or those of `names` (a list).
function M.clean(names)
  local list = M.cleanable()
  if type(names) == "table" then
    local want = {}
    for _, n in ipairs(names) do want[n] = true end
    local some = {}
    for _, it in ipairs(list) do
      if want[it.name] then some[#some + 1] = it end
    end
    list = some
  end
  M.delete(list, {
    summary = function(failed)
      if require("hako.screen").is_open() then return end
      local n = #list - #failed
      ranma.toast("hako: deleted " .. n .. (n == 1 and " clone" or " clones"))
    end,
  })
end

-- A plugin declared in a file of its own: delete the file and the clone,
-- and reload. (The screen asks first; this is the answer.)
function M.remove(name)
  local p = state.by_name[name or ""]
  if not (p and p.single and p.sources[1] ~= "init.lua") then return false end
  hold()
  os.remove(p.sources[1])
  if p.managed and p.installed then
    M.delete({ { name = p.name, path = p.path } }, { loads = true })
  elseif not state.run then
    reload()
  end
  return true
end

-- A plugin declared with `install = true` in a spec hako may not delete
-- (ranma's default setup, init.lua): delete only the clone. The once mark
-- keeps it from being installed again; `i` puts it back. (The screen asks
-- first.)
function M.remove_clone(name)
  local p = state.by_name[name or ""]
  if not (p and p.install and p.managed and p.installed) then return false end
  mark_once(p)
  M.delete({ { name = p.name, path = p.path } }, { loads = true })
  return true
end

-- Whether `x` can take this plugin away without touching a spec.
function M.removable_clone(p)
  return p.install == true and p.managed and p.installed
end

-- Lock entries as they land (and drop what no spec declares).
function M.relock(found)
  relock(found)
end

local function set_added(name)
  local all = store():get("added")
  if type(all) ~= "table" then
    all = all and { [all] = true } or {}
  end
  all[name] = true
  store():set("added", all)
end

local function add_one(src, from)
  src = (src or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if src == "" then return nil, "give owner/repo or a URL" end
  local dir = state.imports[1]
  if not dir then return nil, "there is no { import = \"plugins\" } in the setup to write to" end
  local spec = require("hako.spec")
  local name = (src:gsub("/+$", ""):match("([^/:]+)$") or src):gsub("%.git$", "")
  local file = dir .. "/" .. spec.main_of(name) .. ".lua"
  if util.exists(file) then return nil, util.tilde(file) .. " exists" end
  os.execute("mkdir -p " .. util.quote(dir))
  local by = from and ("-- written by hako, from " .. from .. ";\n-- yours to edit") or "-- written by hako; yours to edit"
  local ok, err = util.write(file, "-- " .. util.tilde(file) .. "\n" .. by .. "\nreturn {\n  "
    .. string.format("%q", src) .. ",\n}\n")
  if not ok then return nil, tostring(err) end
  set_added(name)
  -- Adding is asking for it: the load the save sets off installs it.
  M.set_pending(name, true)
  -- And it is cloned now too (by M.add), not only by that load: a reload
  -- that fails keeps the old configuration, which has never heard of this
  -- plugin. An init.lua whose bar names the plugin's module before it is
  -- installed fails exactly so, and then nothing would ever install it. A
  -- reload that works stops this clone, and the pending install takes over.
  local ctx = spec.new(ranma.config_dir)
  spec.read(ctx, { src }, file, true)
  local p = ctx.by_name[name]
  if p and not p.dir then
    p.errors, p.managed, p.wanted, p.on = {}, true, true, true
    p.path = state.root .. "/" .. p.name
    p.installed = util.is_dir(p.path)
  end
  return name, nil, p
end

-- Write lua/<import>/<name>.lua with the spec; saving it reloads ranma, which
-- installs it. Takes owner/repo or a URL, several separated by spaces, or a
-- list (of those, or of { src, from }). Returns the names written, as a list
-- (nil when none was), and why the others were not (nil when all were): one
-- bad name among several must still be said.
function M.add(src, from)
  local list = {}
  if type(src) == "table" then
    for _, it in ipairs(src) do
      if type(it) == "table" then
        list[#list + 1] = { src = it.src or it.repo or it[1], from = it.from or from }
      else
        list[#list + 1] = { src = tostring(it), from = from }
      end
    end
  elseif type(src) == "string" and src:find("%s") and not src:find("^https?://") and not src:find("^file://") and not src:find("^git@") then
    for w in src:gmatch("%S+") do list[#list + 1] = { src = w, from = from } end
  else
    list[1] = { src = src, from = from }
  end

  if #list == 0 then return nil, "give owner/repo or a URL" end
  -- A spec file written sets off a reload: held, so that the clone below
  -- runs to its end and the queue reloads once after it.
  hold()

  local names, errs, to_clone = {}, {}, {}
  for _, it in ipairs(list) do
    local name, err, p = add_one(it.src, it.from)
    if name then
      names[#names + 1] = name
      if p and not p.installed then to_clone[#to_clone + 1] = p end
    else
      errs[#errs + 1] = err
    end
  end


  -- Cloned now, not only by the load the save sets off: a reload that fails
  -- keeps the old configuration, which has never heard of this plugin.
  install_list(to_clone, { quiet = true })

  local why = #errs > 0 and table.concat(errs, "; ") or nil
  if #names == 0 then return nil, why end
  return names, why
end


-- ---------------------------------------------------------------------------
-- Once ranma has loaded.
-- ---------------------------------------------------------------------------

-- Updates a reload stopped after the checkout moved: lock each where it is
-- now, and run the build the reload cut off.
local function finish_landed()
  local all = store():get("landing") or {}
  if next(all) == nil then return end
  store():set("landing", nil)
  local found, rebuild = {}, {}
  for name, e in pairs(all) do
    local p = state.by_name[name]
    if p and p.installed then
      local commit, branch = util.git_head(p.path)
      if commit then
        found[name] = { commit = commit, branch = branch, tag = p.tag }
        set_update(name, nil)
        set_queued(name, nil)
        if e.build and p.build then rebuild[#rebuild + 1] = name end
      end
    end
  end
  relock(found)
  for _, name in ipairs(rebuild) do M.rebuild(name) end
end

-- Install what is missing and asked for, take up updates a reload stopped,
-- and check when it is time.
function M.after_load()
  util.later(finish_landed)
  util.later(function()
    -- Clones a reload stopped half made: no job of this configuration is
    -- making them. Only old ones, though: another server may be cloning
    -- into a newer one right now (see part_dir).
    ranma.spawn({ "find", state.root, "-maxdepth", "1", "-name", ".part-*", "-mmin", "+10",
      "-exec", "rm", "-rf", "--", "{}", "+" }, { timeout = 60 })
    -- A failed clone whose plugin is installed after all (another server
    -- cloned it) is not a failure any more.
    for name, f in pairs(M.failures()) do
      local p = state.by_name[name]
      if f.task == "clone" and p and p.installed then set_failure(name, nil) end
    end
    -- Updates a reload stopped go on, in the same queue as the installs.
    local function resume()
      local q = queued()
      store():set("queued", nil)
      local list = {}
      for _, p in ipairs(managed()) do
        if q[p.name] and p.installed then list[#list + 1] = p end
      end
      if #list > 0 then update_list(list) end
    end
    local missing, asked = {}, {}
    local wanted = pending()
    -- `install = true` is asked for by the spec itself: the defaults ranma
    -- brings declare what should be there on a first start. At most one try
    -- an hour, so an offline box is not told on every reload. The store is
    -- on disk and outlives the server, hence a time rather than a flag.
    local tried = store():get("auto_tried") or {}
    local now = os.time()
    local had = once()
    for _, p in ipairs(managed()) do
      if p.installed then mark_once(p) end
      if not p.installed then
        -- Installed once and deleted since: the user's choice, so neither
        -- installed again nor counted among what is missing.
        local removed = p.install and had[p.name]
        if not removed then missing[#missing + 1] = p.name end
        if wanted[p.name] then
          asked[#asked + 1] = p
        elseif p.install and not removed and now - (tried[p.name] or 0) >= 3600 then
          tried[p.name] = now
          asked[#asked + 1] = p
        end
      else
        wanted[p.name] = nil
      end
    end
    store():set("pending", wanted)
    store():set("auto_tried", tried)
    if #missing == 0 then return resume() end
    local auto = ranma.get("hako.install_missing")
    local list = {}
    if auto then
      for _, name in ipairs(missing) do list[#list + 1] = state.by_name[name] end
    else
      list = asked
    end
    if #list > 0 then
      local screen = require("hako.screen")
      -- The screen a reload kept is the user's already; one opened here is
      -- to show what is being installed.
      if not screen.is_open() then
        local n = #list
        screen.open({ reason = "opened to install " .. n .. (n == 1 and " plugin" or " plugins") })
      end
      -- What was asked for is remembered already; the rest is hako's own.
      install_list(list, nil, true)
      return resume()
    end
    -- Declared and not installed, and nobody asked: say so, once for each
    -- new set of names, and let them pick.
    resume()
    table.sort(missing)
    local key = table.concat(missing, ",")
    if store():get("told_missing") == key then return end
    store():set("told_missing", key)
    local open = require("hako.screen").key_name()
    ranma.toast(#missing .. (#missing == 1 and " plugin is" or " plugins are") .. " declared, not installed: "
      .. (open or "hako") .. " shows them; i installs one, I all.")
  end)
  local function due()
    if not ranma.get("hako.check") then return end
    local hours = ranma.get("hako.check_hours") or 6
    local last = store():get("checked_at") or 0
    if os.time() - last >= hours * 3600 then M.check(nil, true) end
  end
  -- Not at once: the first minute after a start is for the user.
  ranma.defer(60 * 1000, due)
  ranma.every(30 * 60 * 1000, due)
end

return M
