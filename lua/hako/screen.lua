-- hako's screen, from the handoff HAKO_REWORK (doc/handoffs/): one list
-- that never closes, never jumps and never refuses a key. Every plugin, and
-- what the lists offer, in groups by what needs you; groups fold; one filter
-- line takes names, states, #tags and from:list; the queue's run is on the
-- rule above the keys. doc/SCREEN.md is the account, with where it departs
-- from the handoff.
local util = require("hako.util")
local state = require("hako.state")
local ops = require("hako.ops")
local browse = require("hako.browse")
local lists = require("hako.lists")
local filter = require("hako.filter")

local M = {}

local GROUPS = {
  "Failed", "Updates", "Not installed", "Not in spec", "Installed", "Not managed",
  "Available", "Needs a newer ranma", "Lists",
}
-- The groups that need you: while one has rows, Installed starts folded.
local NEEDS_YOU = { Failed = true, Updates = true, ["Not installed"] = true, ["Not in spec"] = true }
-- Load times this long or longer are worth a word.
local SLOW_MS = 2

local screen        -- the open screen's handle, or nil
local reason        -- why it opened by itself (the body's first line), or nil
local query = ""    -- what the filter line holds
local marked = {}   -- ids an ask would delete: the `deletes` mark
local last_row      -- the row a key last acted on
local refresh       -- forward declaration
local refresh_due = false
local sizes = {}    -- stray name -> { kb, age }, filled in the background
local ask_status    -- a standing ask's status, kept over background redraws
local clears = false -- whether this ranma's s:set takes status = false
local show_last = false -- the run that ended is said on the rule until a key
local was_running = false
local shown = {}    -- the items the filter shows now, for the capitals
local asking_age = {} -- commits whose time is being read

local function has(cap)
  return ranma.has ~= nil and ranma.has(cap)
end

local function store()
  return state.store
end

-- A status to set: nil means "no status", which s:set reads as "unchanged"
-- unless it is false (a ranma from before that keeps the old one instead).
local function st(v)
  if v ~= nil then return v end
  if clears then return false end
  return nil
end

-- ---------------------------------------------------------------------------
-- Where things are.
-- ---------------------------------------------------------------------------

local function config_dir()
  return ranma.config_dir or (util.HOME .. "/.config/ranma")
end

-- Where a plugin was declared: "init.lua:3", "lua/plugins/compose.lua:1".
local function declared(p)
  local src = p.sources and p.sources[1]
  if not src then return nil end
  local file = src == "init.lua" and (config_dir() .. "/init.lua") or src
  local line = p.src and util.find_line(file, p.src)
  local short = src == "init.lua" and "init.lua" or util.tilde(src):gsub("^" .. util.tilde(config_dir()):gsub("%p", "%%%0") .. "/", "")
  return short .. (line and (":" .. line) or ""), file, line
end

local function note_of(p)
  if p.dir then return util.tilde(p.dir) end
  local d = declared(p)
  return d and (d:gsub("^lua/", "")) or "no spec"
end

local function hand_cloned()
  local out = {}
  local base = config_dir() .. "/pack"
  for _, pack in ipairs(util.ls(base)) do
    for _, name in ipairs(util.ls(base .. "/" .. pack .. "/start")) do
      out[#out + 1] = { name = name, where = "pack/" .. pack .. "/start/" .. name, path = base .. "/" .. pack .. "/start/" .. name }
    end
  end
  return out
end

local function strays()
  local out = {}
  for _, c in ipairs(ops.cleanable()) do
    if not state.by_name[c.name] then out[#out + 1] = c end
  end
  return out
end

-- A clone's size and when it last changed, read in the background once.
local function measure(item)
  if sizes[item.name] then return end
  sizes[item.name] = {}
  ranma.spawn({ "du", "-sk", item.path }, {
    timeout = 10,
    on_exit = function(r)
      sizes[item.name].kb = tonumber((r.stdout or ""):match("^(%d+)"))
      M.changed()
    end,
  })
  ranma.spawn({ "git", "-C", item.path, "log", "-1", "--format=%cr" }, {
    timeout = 10,
    on_exit = function(r)
      sizes[item.name].age = (r.stdout or ""):gsub("%s+$", "")
      M.changed()
    end,
  })
end

local function size_of(name)
  local s = sizes[name] or {}
  return s.kb and util.human_kb(s.kb) or "…", s.age
end

-- When the commit a plugin sits at was made: read once per commit in the
-- background, and kept in the store by its hash, so it is read again only
-- when the plugin moves.
local function commit_time(p)
  local sha = p.installed and util.git_head(p.path)
  if not sha then return nil end
  local all = store():get("ages") or {}
  if all[sha] then return all[sha] end
  if not asking_age[sha] then
    asking_age[sha] = true
    ranma.spawn({ "git", "-C", p.path, "log", "-1", "--format=%ct", sha }, {
      timeout = 10,
      on_exit = function(r)
        local t = tonumber((r.stdout or ""):match("%d+"))
        if not t then return end
        local a = store():get("ages") or {}
        a[sha] = t
        store():set("ages", a)
        M.changed()
      end,
    })
  end
  return nil
end

-- Only the commits plugins sit at now are worth keeping.
local function prune_ages()
  local all = store():get("ages")
  if not all then return end
  local keep = {}
  for _, p in ipairs(state.plugins) do
    local sha = p.installed and util.git_head(p.path)
    if sha and all[sha] then keep[sha] = all[sha] end
  end
  store():set("ages", keep)
end

-- ---------------------------------------------------------------------------
-- What a plugin is to the user.
-- ---------------------------------------------------------------------------

-- The state a plugin is in, as the first handoff's table names them.
local function state_of(p)
  local f = ops.failures()[p.name]
  if f then return "failtask" end
  if #p.errors > 0 then return "failload" end
  if not p.wanted then return "disabled" end
  if not p.installed then return p.managed and "missing" or "failload" end
  local up = ops.updates()[p.name]
  if up and up.n > 0 and not (p.pin or p.commit) then return "update" end
  if not p.on then return "disabled" end
  if not p.managed then return "local" end
  if p.pin or p.commit or p.tag then return "pinned" end
  local commit = util.git_head(p.path)
  local locked = state.lock[p.name]
  if locked and commit and locked.commit ~= commit then return "offlock" end
  return "loaded"
end

local GROUP_OF = {
  failtask = "Failed", failload = "Failed", update = "Updates", missing = "Not installed",
}

local function slow(p)
  return p.ms and p.loaded and p.ms >= SLOW_MS
end

-- The filter's state words a plugin is in.
local function states_of(p, st)
  return {
    failed = st == "failtask" or st == "failload" or nil,
    updates = st == "update" or nil,
    missing = st == "missing" or nil,
    off = st == "disabled" or nil,
    slow = slow(p) or nil,
    ["local"] = not p.managed or nil,
    pinned = (p.pin or p.commit or p.tag) and true or nil,
    working = ops.job(p.name) ~= nil or nil,
  }
end

-- ---------------------------------------------------------------------------
-- Details.
-- ---------------------------------------------------------------------------

local function push(list, b)
  if b then list[#list + 1] = b end
end

local function commit_facts(p, extra)
  local items = { "facts" }
  local commit, branch = util.git_head(p.path)
  if p.tag then
    items[#items + 1] = { "tag", p.tag }
  elseif branch then
    items[#items + 1] = { "branch", branch }
  end
  if commit then items[#items + 1] = { "at", commit:sub(1, 7) } end
  for _, e in ipairs(extra or {}) do items[#items + 1] = e end
  if p.ms and p.loaded then
    items[#items + 1] = { "load", string.format("%.1fms", p.ms), role = slow(p) and "accent" or nil }
  end
  return items
end

-- Its tags and the lists that name it, when a list does.
local function list_facts(e)
  if not e then return nil end
  local f = { "facts" }
  if #e.tags > 0 then f[#f + 1] = { "tags", table.concat(e.tags, ", ") } end
  f[#f + 1] = { "from", table.concat(e.from, ", ") }
  return f
end

local function from_facts(p)
  local d = declared(p)
  return d and { "facts", { "from", d } } or nil
end

local function url_text(p)
  return (p.url or ""):gsub("^%a+://", ""):gsub("%.git$", "")
end

-- The error's file and line, from a Lua error ("…/init.lua:42: …").
local function error_place(msg)
  local file, line = (msg or ""):match("(/[^:%s]+%.lua):(%d+):")
  return file, tonumber(line)
end

-- An error as the handoff writes it: `plugin/x.lua:42: attempt to …`, the
-- plugin's own path left off, one paragraph, no traceback.
local function short_error(p, msg)
  msg = (msg or ""):gsub("\nstack traceback:.*$", ""):gsub("^runtime error:%s*", "")
  msg = msg:gsub("%s*\n%s*", " ")
  if p and p.path then msg = msg:gsub(p.path:gsub("%p", "%%%0") .. "/", "") end
  return (msg:gsub(util.HOME:gsub("%p", "%%%0"), "~"))
end

-- The newest update in the history for a plugin.
local function last_update(name)
  for _, e in ipairs(ops.history()) do
    if e.name == name then return e end
  end
  return nil
end

local function detail_for(p, st, e)
  local d = {}
  local t = state.tasks[p.name]
  local j = ops.job(p.name)
  if t then
    push(d, { "log", lines = t.tail })
    if e then push(d, { "text", e.description, max = 1 }) end
    push(d, commit_facts(p))
    push(d, from_facts(p))
    return d
  end
  if j then
    push(d, { "text", j.status == "queued" and ("Waiting to " .. j.op .. ": c drops it.") or "Being stopped.", role = "dim" })
  end
  if st == "update" then
    local up = ops.updates()[p.name]
    local lines = {}
    for _, l in ipairs(up.log or {}) do
      local hash, subject = l:match("^(%S+)%s+(.*)$")
      lines[#lines + 1] = { { (hash or "") .. " ", "num" }, { subject or l } }
    end
    push(d, { "log", lines = lines })
    push(d, commit_facts(p, { { "behind", tostring(up.n), role = "accent", strong = true } }))
    push(d, from_facts(p))
  elseif st == "failload" then
    local err = p.errors[1] or ("no directory at " .. util.tilde(p.path))
    push(d, { "text", short_error(p, err), role = "urgent", max = 2 })
    local file, line = error_place(err)
    if file then
      local rel = file:sub(1, #p.path + 1) == p.path .. "/" and file:sub(#p.path + 2) or util.tilde(file)
      push(d, { "text", "e opens " .. rel .. ":" .. line .. " in a pane.", role = "dim", max = 1 })
    end
    push(d, commit_facts(p, { { "", p.loaded == false and "not loaded" or "loaded", role = "urgent" } }))
    push(d, from_facts(p))
  elseif st == "failtask" then
    local f = ops.failures()[p.name]
    local lines = {}
    if f.cmd then lines[1] = { { "$ " .. f.cmd, "strong" } } end
    for _, l in ipairs(f.tail or {}) do lines[#lines + 1] = l end
    push(d, { "log", lines = lines })
    if f.task == "build" then
      push(d, { "text", "u builds it again. The checkout moved; the lock did not.", max = 1 })
    end
    local facts = { "facts", { f.task or "task", f.code and ("exit " .. f.code) or "failed", role = "urgent", strong = true } }
    local commit = util.git_head(p.path)
    if commit then facts[#facts + 1] = { "at", commit:sub(1, 7) } end
    push(d, facts)
    push(d, from_facts(p))
  elseif st == "missing" then
    push(d, { "text", "Declared, not cloned yet: i installs it, and so does the next sync.", max = 2 })
    push(d, { "facts", { "", url_text(p) } })
    push(d, from_facts(p))
  elseif st == "disabled" then
    if not p.wanted then
      push(d, { "text", p.installed and "enabled = false: not loaded, and clean deletes its clone."
        or "enabled = false: not installed, not loaded.", max = 2 })
    else
      push(d, { "text", "cond = false: installed and updated, not loaded.", max = 2 })
    end
    push(d, commit_facts(p))
    push(d, from_facts(p))
  elseif st == "local" then
    push(d, { "text", "Your checkout: loaded as it is, never fetched, reset or deleted.", max = 2 })
    push(d, { "facts", { "dir", util.tilde(p.path) } })
    push(d, commit_facts(p))
  elseif st == "pinned" then
    local why = p.pin and "pin = true: update and sync skip it."
      or p.commit and ("commit = " .. p.commit:sub(1, 7) .. ": it stays there.")
      or ("tag = " .. p.tag .. ": update follows the tag.")
    push(d, { "text", why, max = 2 })
    push(d, commit_facts(p))
    push(d, list_facts(e))
    push(d, from_facts(p))
  elseif st == "offlock" then
    local commit = util.git_head(p.path) or "?"
    push(d, { "text", "At " .. commit:sub(1, 7) .. "; the lock says " .. state.lock[p.name].commit:sub(1, 7)
      .. ". r goes back to it; u updates and locks.", role = "accent", max = 2 })
    push(d, commit_facts(p))
    push(d, from_facts(p))
  else
    local up = last_update(p.name)
    local r = ops.results()[p.name]
    if r and r[1]:find("cloned") and e then
      push(d, { "text", "Installed. " .. e.description, max = 2 })
    elseif up and #up.commits > 0 then
      local n = #up.commits
      push(d, { "text", "Up to date. Updated " .. util.age(up.time) .. " ago: " .. n .. (n == 1 and " commit" or " commits")
        .. ", l shows what " .. (n == 1 and "it" or "they") .. " brought.", max = 2 })
    else
      local checked = store():get("checked_at")
      push(d, { "text", "Up to date" .. (checked and (" · checked " .. util.age(checked) .. " ago") or ""), role = "dim" })
    end
    push(d, commit_facts(p))
    push(d, list_facts(e))
    push(d, from_facts(p))
  end
  return d
end

-- ---------------------------------------------------------------------------
-- Keys.
-- ---------------------------------------------------------------------------

local function editor_at(file, line)
  ranma.action("exec " .. util.editor() .. (line and (" +" .. line) or "") .. " " .. util.quote(file))
end

local function open_dir(path)
  ranma.action("exec cd " .. util.quote(path) .. " && exec \"${SHELL:-sh}\"")
end

-- A key's function. It notes the row, and a key is what ends the word on
-- the rule about the run that ended.
local function on(id, fn)
  return function(...)
    last_row = id
    if show_last then
      show_last = false
      M.changed()
    end
    return fn(...)
  end
end

local ask_remove, ask_clean, ask_delete_stray, show_log, ask_add, ask_add_list, ask_remove_list

-- The names the filter shows now, of one kind: what the capitals act on.
local function shown_names(kind)
  local out = {}
  for _, it in ipairs(shown) do
    if it.kind == kind then out[#out + 1] = it.name end
  end
  return out
end

local function update_shown()
  local n = shown_names("installed")
  if #n == 0 then return ranma.notify("hako: nothing shown to update") end
  ops.update(n)
end

local function restore_shown()
  local n = shown_names("installed")
  if #n == 0 then return ranma.notify("hako: nothing shown to restore") end
  ops.restore(n)
end

-- I: every plugin shown that can be installed, declared or from a list.
local function install_shown(only)
  local missing, entries = {}, {}
  for _, it in ipairs(only or shown) do
    if it.kind == "missing" then missing[#missing + 1] = it.name end
    if it.kind == "available" then entries[#entries + 1] = { src = it.entry.repo, from = it.entry.from[1] } end
  end
  if #missing + #entries == 0 then return ranma.notify("hako: nothing shown to install") end
  if #missing > 0 then ops.install(missing) end
  if #entries > 0 then
    local _, err = ops.add(entries)
    if err then ranma.toast("hako: " .. err, { urgent = true }) end
  end
end

local function install_entry(e)
  local _, err = ops.add(e.repo, e.from[1])
  if err then ranma.toast("hako: " .. err, { urgent = true }) end
end

local function cancel_pair(id, name)
  return { "c", "cancel", on(id, function() ops.cancel(name) end), all = { "C", on(id, function() ops.cancel_all() end) } }
end

local function keys_for(p, st)
  local id = p.name
  local k = {
    u = { "u", "update", on(id, function() ops.update(p.name) end), all = { "U", on(id, update_shown) } },
    i = { "i", "install", on(id, function() ops.install(p.name) end), all = { "I", on(id, function() install_shown() end) } },
    r = { "r", "restore", on(id, function() ops.restore(p.name) end), all = { "R", on(id, restore_shown) } },
    x = { "x", "remove", on(id, function() ask_remove(p) end), all = { "X", on(id, function() ask_clean() end) } },
    l = { "l", "log", on(id, function() show_log() end) },
    e = { "e", "edit", on(id, function()
      local file, line = error_place(p.errors[1])
      if not file then file, line = select(2, declared(p)) end
      if file then editor_at(file, line) end
    end) },
    enter = { "enter", "open", on(id, function() if p.installed then open_dir(p.path) end end) },
  }
  -- Its repository's page, for every plugin that has one (a local one has none).
  local web = util.web_url(p.url)
  local function with_web(list)
    if web then list[#list + 1] = { "w", "web", on(id, function() util.open_url(web) end) } end
    return list
  end
  if ops.job(p.name) then
    local list = { cancel_pair(id, p.name) }
    with_web(list)
    list[#list + 1] = k.enter
    return list
  end
  local by = {
    loaded = { k.u, k.l, k.x },
    update = { k.u, k.l, k.x },
    failload = { k.e, k.u, k.l },
    failtask = (function()
      local f = ops.failures()[p.name]
      -- u on a failed build builds it again (b is gone).
      if f and f.task == "build" then
        return { { "u", "build", on(id, function() ops.rebuild(p.name) end), all = { "U", on(id, update_shown) } }, k.l, k.x }
      end
      if f and f.task == "clone" then return { k.i, k.x } end
      return { k.u, k.enter, k.l }
    end)(),
    missing = { k.i, k.x },
    -- enabled = false is as if undeclared: nothing to update.
    disabled = p.wanted and { k.u, k.x } or { k.x },
    ["local"] = { k.enter, k.x },
    pinned = { k.r, k.l, k.x },
    offlock = { k.r, k.u, k.l },
  }
  return with_web(by[st] or by.loaded)
end

-- ---------------------------------------------------------------------------
-- Rows.
-- ---------------------------------------------------------------------------

-- A row's value while a job has it, then how its job ended, then `plain`.
local function value_of(name, plain)
  local j = ops.job(name)
  if j then
    if j.status == "queued" then return { "queued", "dim" } end
    if j.status == "cancelling" then return { "cancelling", "dim" } end
    local t = state.tasks[name]
    if t then
      if t.frac then return { meter = math.max(0, math.min(1, t.frac)), text = t.task } end
      local s = os.time() - t.since
      return { text = t.task, time = string.format("%d:%02d", s // 60, s % 60) }
    end
  end
  local r = ops.results()[name]
  if r then return { r[1], r[2] } end
  return plain
end

local function plain_value(p, st)
  if st == "update" then return { "↑ " .. ops.updates()[p.name].n, "accent" } end
  if st == "failload" then return { p.installed and "✗ load" or "✗ no dir", "urgent" } end
  if st == "failtask" then return { "✗ " .. (ops.failures()[p.name].task or "task"), "urgent" } end
  if st == "missing" then return { "○ missing", "normal" } end
  if st == "disabled" then return { "– off", "dim" } end
  if slow(p) then return { string.format("slow %.1fms", p.ms), "accent" } end
  if p.tag then return { p.tag, "dim" } end
  local t = commit_time(p)
  return { t and (util.age(t) .. " ago") or "", "dim" }
end

local function is_added(name)
  local added = store():get("added")
  return (type(added) == "table" and added[name]) or added == name
end

local function plugin_item(p, es)
  local st = state_of(p)
  local e = browse.entry_for(p, es)
  local mark
  if marked[p.name] then
    mark = { "deletes", "urgent" }
  elseif is_added(p.name) then
    mark = { "new", "accent" }
  elseif not p.managed then
    mark = { "local", "dim" }
  elseif p.pin or p.commit or p.tag then
    mark = { "pinned", "dim" }
  elseif st == "offlock" then
    mark = { "off lock", "accent" }
  end
  local item = e and browse.filter_item(e) or { hay = p.name }
  item.states = states_of(p, st)
  local kind = (p.managed and p.wanted) and (p.installed and "installed" or "missing") or "other"
  return {
    id = p.name, name = p.name, kind = kind, group = GROUP_OF[st] or "Installed", item = item, state = st, p = p,
    row = {
      "row", id = p.name, name = p.name, mark = mark, note = note_of(p),
      value = value_of(p.name, plain_value(p, st)), keys = keys_for(p, st), detail = detail_for(p, st, e),
      group = p.main,
    },
  }
end

local function spec_item(e, i)
  local id = "spec:" .. i
  local file = e.source == "init.lua" and (config_dir() .. "/init.lua") or e.source
  local line = util.find_line(file, e.spec)
  local where = (e.source == "init.lua" and "init.lua" or util.tilde(e.source)) .. (line and (":" .. line) or "")
  local name = (e.spec:gsub("/+$", ""):match("([^/:]+)$") or e.spec):gsub("%.git$", "")
  return {
    id = id, name = name, kind = "spec", group = "Failed", item = { hay = name, states = { failed = true } },
    row = {
      "row", id = id, name = name, note = where, value = { "✗ spec", "urgent" },
      keys = { { "e", "edit", on(id, function() editor_at(file, line) end) } },
      detail = { { "text", e.error, role = "urgent", max = 2 }, { "facts", { "from", where } } },
    },
  }
end

local function stray_item(it)
  measure(it)
  local size, age = size_of(it.name)
  return {
    id = it.name, name = it.name, kind = "stray", group = "Not in spec", stray = it,
    item = { hay = it.name, states = { stray = true, working = ops.job(it.name) and true or nil } },
    row = {
      "row", id = it.name, name = it.name, note = "no spec",
      mark = marked[it.name] and { "deletes", "urgent" } or nil,
      value = value_of(it.name, { "◇ " .. size, "dim" }),
      keys = {
        { "x", "delete", on(it.name, function() ask_delete_stray(it) end), all = { "X", on(it.name, function() ask_clean() end) } },
        { "enter", "open", on(it.name, function() open_dir(it.path) end) },
      },
      detail = {
        { "text", "No spec declares it. x deletes this clone, X every stray shown; both ask first.", max = 2 },
        { "facts", { "dir", util.tilde(it.path) }, { "size", size }, { "changed", age or "…" } },
      },
    },
  }
end

local function hand_item(h)
  local commit = util.git_head(h.path)
  local id = "pack:" .. h.where
  return {
    id = id, name = h.name, kind = "hand", group = "Not managed", item = { hay = h.name, states = { ["local"] = true } },
    row = {
      "row", id = id, name = h.name, note = h.where, mark = { "local", "dim" }, value = { "", "dim" },
      keys = { { "enter", "open", on(id, function() open_dir(h.path) end) } },
      detail = {
        { "text", "Cloned by hand into pack/*/start/: ranma loads it; hako leaves it be.", max = 2 },
        { "facts", commit and { "at", commit:sub(1, 7) } or { "", "not a git checkout" } },
      },
    },
  }
end

-- What the lists' rows ask of the screen.
local browse_ctx = {
  on = on,
  added = is_added,
  install_entry = function(e) install_entry(e) end,
  install_shown = function() install_shown() end,
  toggle = function(l)
    lists.toggle(l.url)
    if not l.on then browse.fetch(false, M.changed) end
    M.changed()
  end,
  ask_remove = function(l) ask_remove_list(l) end,
  ask_add_list = function() ask_add_list() end,
}

-- Every row, as items: { id, name, kind, group, row, item (what the filter
-- reads) }. The lists' rows come last; an entry a spec now declares is that
-- plugin's row.
local function items()
  local ls = browse.lists()
  local es = browse.entries(ls)
  local out = {}
  for i, e in ipairs(state.spec_errors) do out[#out + 1] = spec_item(e, i) end
  for _, p in ipairs(state.plugins) do out[#out + 1] = plugin_item(p, es) end
  for _, s in ipairs(strays()) do out[#out + 1] = stray_item(s) end
  for _, h in ipairs(hand_cloned()) do out[#out + 1] = hand_item(h) end
  for _, b in ipairs(browse.items(browse_ctx, ls, es)) do
    local e = b.entry
    if e then
      b.row.value = value_of(e.name, b.row.value)
      if ops.job(e.name) then
        b.row.keys = { cancel_pair(e.name, e.name) }
        local t = state.tasks[e.name]
        if t then b.row.detail = { { "log", lines = t.tail }, { "text", e.description, max = 1 },
          { "facts", { "from", table.concat(e.from, ", ") } } } end
      end
      b.kind = b.group == "Available" and "available" or "newer"
      b.name, b.id = e.name, e.name
    else
      b.kind = "list"
      b.id, b.name = b.row.id, b.row.name
    end
    out[#out + 1] = b
  end
  return out, ls, es
end

-- ---------------------------------------------------------------------------
-- Groups. A row never changes group while the screen is open: the groups
-- are worked out when the screen opens and when the filter changes, and
-- kept in the store so a reload does not move them either.
-- ---------------------------------------------------------------------------

local function placed()
  return store():get("placed") or {}
end

local function regroup(all)
  local pl, needs = {}, false
  local f = filter.parse(query)
  for _, it in ipairs(all) do
    pl[it.id] = it.group
    if NEEDS_YOU[it.group] and (f.empty or filter.matches(it.item, f)) then needs = true end
  end
  store():set("placed", pl)
  store():set("installed_folded", needs)
  store():set("query", query)
end

local function group_tag(g, rows, ls)
  if g == "Installed" then
    local off, sl = 0, 0
    for _, it in ipairs(rows) do
      if it.state == "disabled" then off = off + 1 end
      if it.p and slow(it.p) then sl = sl + 1 end
    end
    local parts = {}
    if off > 0 then parts[#parts + 1] = off .. " off" end
    if sl > 0 then parts[#parts + 1] = sl .. " slow" end
    if #parts == 0 then return nil end
    parts[#parts + 1] = "rest fine"
    return table.concat(parts, " · ")
  elseif g == "Available" then
    local from = 0
    for _, l in ipairs(ls) do if l.on and l.list then from = from + 1 end end
    return "from " .. from .. (from == 1 and " list" or " lists")
  elseif g == "Lists" then
    local n = browse.failed(ls)
    if browse.fetching() > 0 then return "fetching" end
    if n > 0 then return n .. " failed" end
  end
  return nil
end

local function fold_default(g)
  if g == "Installed" then return store():get("installed_folded") == true end
  return g == "Not managed" or g == "Available" or g == "Needs a newer ranma" or g == "Lists"
end

-- A heading's keys: lowercase on the group's rows, the capital on every
-- row shown.
local function heading_keys(g, rows)
  local id = "g:" .. g
  local inst, miss, strs, busy = {}, {}, {}, {}
  for _, it in ipairs(rows) do
    if it.kind == "installed" then inst[#inst + 1] = it.name end
    if it.kind == "missing" or it.kind == "available" then miss[#miss + 1] = it end
    if it.kind == "stray" then strs[#strs + 1] = it.name end
    if ops.job(it.name) then busy[#busy + 1] = it.name end
  end
  local k = {}
  if #inst > 0 then
    k[#k + 1] = { "u", "update these", on(id, function() ops.update(inst) end), all = { "U", on(id, update_shown) } }
  end
  if #miss > 0 then
    k[#k + 1] = { "i", "install these", on(id, function() install_shown(miss) end), all = { "I", on(id, function() install_shown() end) } }
  end
  if #strs > 0 then
    k[#k + 1] = { "x", "delete these", on(id, function() ask_clean(strs) end), all = { "X", on(id, function() ask_clean() end) } }
  end
  if g == "Lists" then
    k[#k + 1] = { "a", "add a list", on(id, function() ask_add_list() end) }
  end
  if #busy > 0 then
    k[#k + 1] = { "c", "cancel these", on(id, function() for _, n in ipairs(busy) do ops.cancel(n) end end),
      all = { "C", on(id, function() ops.cancel_all() end) } }
  end
  return k
end

local function heading(g, rows, ls)
  local n = #rows
  local h = { "heading", g, count = n, tag = group_tag(g, rows, ls) }
  if not has("screen.fold") then return h end
  h.id = "g:" .. g
  h.fold = fold_default(g)
  h.keys = heading_keys(g, rows)
  local what = n .. (n == 1 and " row" or " rows")
  h.detail = { { "text", what .. ". enter folds or opens the group; u, i, x and c act on its rows, the capital on every row shown.", role = "dim", max = 3 } }
  return h
end

local HELP_STATES = "States: " .. table.concat(filter.STATES, " ")

local function filter_help(es, ls, nothing)
  local b = {}
  if nothing then
    b[#b + 1] = { "text", "Nothing matches " .. query .. ".", strong = true }
    b[#b + 1] = { "space" }
    b[#b + 1] = { "text", "Words match names, descriptions and authors.", role = "dim" }
  else
    b[#b + 1] = { "space" }
    b[#b + 1] = { "text", "Capitals act on every row shown: U updates, I installs, R restores, X deletes strays.", role = "dim", max = 2 }
    b[#b + 1] = { "space" }
  end
  b[#b + 1] = { "text", HELP_STATES, role = "dim", max = 2 }
  local tags = browse.tags(es)
  if #tags > 0 then
    if #tags > 12 then tags = { table.unpack(tags, 1, 12) } end
    b[#b + 1] = { "text", "Tags: " .. table.concat(tags, " "), role = "dim", max = 2 }
  end
  local slugs = {}
  for _, l in ipairs(ls) do
    if l.list then slugs[#slugs + 1] = "from:" .. filter.slug(l.list.name, l.url == lists.OFFICIAL) end
  end
  if #slugs > 0 then b[#b + 1] = { "text", "Lists: " .. table.concat(slugs, " "), role = "dim", max = 2 } end
  if nothing then
    b[#b + 1] = { "space" }
    b[#b + 1] = { "text", "ctrl+u clears the line; esc clears the filter.", role = "dim" }
  else
    b[#b + 1] = { "text", "Words add up: /updates #git is what has updates and is tagged git.", role = "dim", max = 2 }
  end
  return b
end

-- Every plugin's load time, added up.
local function load_ms()
  local ms = 0
  for _, p in ipairs(state.plugins) do
    if p.ms and p.loaded then ms = ms + p.ms end
  end
  return ms
end

-- The body, the count, and whether something needs you.
local function body()
  local all, ls, es = items()
  local f = filter.parse(query)
  local pl = placed()
  local by, matched, total, rows = {}, 0, 0, 0
  shown = {}
  for _, it in ipairs(all) do
    if it.kind ~= "list" then total = total + 1 end
    -- A list row is matched by its name alone: states, tags and lists are
    -- the plugins'.
    local ok = f.empty or (it.kind == "list" and #f.states + #f.tags + #f.from == 0 and filter.matches(it.item, f))
      or (it.kind ~= "list" and filter.matches(it.item, f))
    if ok then
      local g = pl[it.id] or it.group
      by[g] = by[g] or {}
      table.insert(by[g], it)
      shown[#shown + 1] = it
      rows = rows + 1
      if it.kind ~= "list" then matched = matched + 1 end
    end
  end
  local out = {}
  local needs = false
  for _, g in ipairs(GROUPS) do
    local rows = by[g]
    if rows and #rows > 0 then
      if NEEDS_YOU[g] then needs = true end
      table.sort(rows, function(a, b) return a.name < b.name end)
      out[#out + 1] = heading(g, rows, ls)
      for _, it in ipairs(rows) do out[#out + 1] = it.row end
    end
  end
  local plugins, browsable = 0, 0
  for _, it in ipairs(all) do
    if it.p then plugins = plugins + 1 end
    if it.kind == "available" then browsable = browsable + 1 end
  end
  -- Why hako opened the screen by itself, until the user opens it.
  if reason and f.empty then table.insert(out, 1, { "text", reason:sub(1, 1):upper() .. reason:sub(2) .. ".", role = "accent" }) end
  local count
  if not f.empty then
    count = matched .. " of " .. total
    local help = filter_help(es, ls, rows == 0)
    if rows == 0 then out = {} end
    for _, b in ipairs(help) do out[#out + 1] = b end
  else
    count = plugins .. (plugins == 1 and " plugin" or " plugins")
    if browsable > 0 then count = count .. " · " .. browsable .. " to browse" end
    if not needs and plugins > 0 then
      local checked = store():get("checked_at")
      table.insert(out, 1, { "text", "Nothing needs you." .. (checked and (" Checked " .. util.age(checked) .. " ago;") or "")
        .. string.format(" all load in %dms.", math.floor(load_ms() + 0.5)), max = 2 })
    elseif needs and has("screen.fold") and store():get("installed_folded") and by.Installed then
      out[#out + 1] = { "space" }
      out[#out + 1] = { "text", "Installed is folded while something above needs you. enter on a folded group opens it; / opens all.", role = "dim", max = 3 }
    end
    local any_on = false
    for _, l in ipairs(ls) do any_on = any_on or l.on end
    if #ls > 0 and not any_on then
      out[#out + 1] = { "space" }
      out[#out + 1] = { "text", "Every list is off: nothing to browse. t on a list turns it on.", role = "dim", max = 2 }
    end
  end
  return out, count
end

-- ---------------------------------------------------------------------------
-- The corner, the rule and the keys.
-- ---------------------------------------------------------------------------

local function plural(n, one, many)
  return n .. " " .. (n == 1 and one or many)
end

local function status()
  if ask_status then return ask_status end
  local run = ops.running()
  if run then
    if run.failed > 0 then return { run.failed .. " failed", "urgent" } end
    local c = ops.counts()
    return { plural(c.running + c.queued + c.cancelling, "task", "tasks"), "accent" }
  end
  local last = ops.last_run()
  if show_last and last then
    if last.failed > 0 then return { last.failed .. " failed", "urgent" } end
    return { "✓ " .. last.done .. " done", "normal" }
  end
  local failed = #state.spec_errors
  for _, p in ipairs(state.plugins) do
    if ops.failures()[p.name] or #p.errors > 0 then failed = failed + 1 end
  end
  if failed > 0 then return { failed .. " failed", "urgent" } end
  local ups = 0
  for _, u in pairs(ops.updates()) do
    if u.n and u.n > 0 then ups = ups + 1 end
  end
  if ups > 0 then return { plural(ups, "update", "updates"), "accent" } end
  return nil
end

local function clock(secs)
  return string.format("%d:%02d", secs // 60, secs % 60)
end

-- The run, on the rule above the keys: segments, and the keys named there.
local function rule()
  local run = ops.running()
  local dim = { " · ", "dim" }
  if run then
    local c = ops.counts()
    local segs = {}
    if c.cancelling > 0 then
      segs[#segs + 1] = { "cancelling " .. c.cancelling, "accent" }
      if run.dropped > 0 then segs[#segs + 1] = dim; segs[#segs + 1] = { run.dropped .. " dropped", "normal" } end
    else
      segs[#segs + 1] = { c.running .. " running", "accent" }
      if c.queued > 0 then segs[#segs + 1] = dim; segs[#segs + 1] = { c.queued .. " queued", "normal" } end
    end
    if run.failed > 0 then segs[#segs + 1] = dim; segs[#segs + 1] = { run.failed .. " failed", "urgent" } end
    return segs, { { "c/C", "cancel" } }
  end
  local last = ops.last_run()
  if show_last and last then
    local segs = { { last.done .. " done in " .. clock(last.secs), "normal" } }
    if last.failed > 0 then segs[#segs + 1] = dim; segs[#segs + 1] = { last.failed .. " failed", "urgent" } end
    if last.cancelled > 0 then segs[#segs + 1] = dim; segs[#segs + 1] = { last.cancelled .. " cancelled", "normal" } end
    if last.reloaded then segs[#segs + 1] = dim; segs[#segs + 1] = { "reloaded", "dim" } end
    return segs, {}
  end
  return false, {}
end

local CARD = {
  { "u U", "update it · every row shown" },
  { "i I", "install it · every row shown" },
  { "x X", "remove it · every stray shown", "asks" },
  { "r R", "back to the lock · every row" },
  { "c C", "cancel its task · the whole run" },
  { "S", "sync: install and update all" },
  { "f", "check for updates" },
  { "a", "add owner/repo or a URL" },
  { "l", "what updates brought" },
  { "e", "open the error at its line" },
  { "w", "its page in the browser" },
  { "o", "its options in settings" },
  { "t", "turn a list off · on", "list" },
  { "u i x c", "on a heading: act on that group" },
  { "enter", "fold or open a group · a folder" },
}

local sync_ask

local function screen_keys()
  local k = {
    { "a", "add", on(nil, function() ask_add() end) },
    { "f", "check", on(nil, function()
      ops.check()
      -- The lists are checked too: f is how a list that failed is tried again.
      browse.fetch(true, M.changed)
    end) },
    { "S", "sync", on(nil, function() sync_ask() end) },
  }
  -- C works on any row while something runs, not only on one with a task.
  if ops.running() then k[#k + 1] = { "C", "cancel all", on(nil, function() ops.cancel_all() end) } end
  return k
end

-- ---------------------------------------------------------------------------
-- The screen.
-- ---------------------------------------------------------------------------

local function rule_fields(t)
  if not has("screen.rule") then return t end
  local segs, keys = rule()
  t.rule = segs
  t.rule_keys = keys
  return t
end

function refresh()
  refresh_due = false
  if not screen then return end
  local running = ops.running() ~= nil
  -- The run just ended with the screen open: say so until the next key.
  if was_running and not running then show_last = true end
  was_running = running
  local b, count = body()
  screen:set(rule_fields { body = b, status = st(status()), count = count, keys = screen_keys() })
end

-- Something changed: redraw soon (many changes in a burst redraw once).
function M.changed()
  if not screen or refresh_due then return end
  refresh_due = true
  ranma.defer(150, refresh)
end

function M.is_open()
  return screen ~= nil
end

-- ---------------------------------------------------------------------------
-- Asks: nothing is deleted on one key.
-- ---------------------------------------------------------------------------

local function asking(t, word, role)
  ask_status = { word, role or "urgent" }
  screen:set { status = ask_status }
  t.keys = t.keys or {}
  screen:ask(t)
end

local function done_asking()
  marked = {}
  ask_status = nil
  refresh()
end

function sync_ask()
  local list = strays()
  if #list == 0 then return ops.sync(false) end
  local lines = {}
  for _, s in ipairs(list) do
    marked[s.name] = true
    local size, age = size_of(s.name)
    lines[#lines + 1] = { { s.name, "strong" }, { "  " .. size .. (age and (" · changed " .. age) or "") } }
  end
  local install, update, skip = 0, 0, 0
  for _, p in ipairs(state.plugins) do
    if p.managed and p.wanted then
      if not p.installed then install = install + 1
      elseif p.pin or p.commit then skip = skip + 1
      else update = update + 1 end
    elseif not p.managed then
      skip = skip + 1
    end
  end
  refresh()
  screen:set { select = list[1].name }
  asking({
    blocks = {
      { "text", "Sync deletes " .. plural(#list, "clone", "clones") .. " no spec declares:", role = "urgent", strong = true },
      { "log", lines = lines },
      { "text", "Then it installs " .. install .. ", updates " .. update .. " and skips " .. skip .. " (local, pinned).", max = 2 },
      { "space" },
    },
    keys = {
      { "y", "sync", function() done_asking(); ops.sync(true) end, role = "urgent" },
      { "n", "sync, keep it", function() done_asking(); ops.sync(false) end },
      { "esc", "cancel", done_asking },
    },
  }, "sync?")
end

function ask_remove(p)
  local where, file, line = declared(p)
  local function clone_line()
    measure({ name = p.name, path = p.path })
    local size = size_of(p.name)
    return { { util.tilde(p.path):gsub("^.*/([^/]+/[^/]+)$", "%1"), "strong" }, { "    " .. size } }
  end
  if p.single and p.sources[1] ~= "init.lua" then
    marked[p.name] = true
    refresh()
    local lines = { { { (where:gsub(":%d+$", "")), "strong" }, { "    1 spec" } } }
    if p.managed and p.installed then lines[2] = clone_line() end
    return asking({
      blocks = {
        { "text", "Remove " .. p.name .. "?", role = "urgent", strong = true },
        { "text", p.managed and p.installed and "Deletes its spec file and its clone:" or "Deletes its spec file:" },
        { "log", lines = lines },
        { "text", "ranma reloads after; this screen stays open.", role = "dim" },
      },
      keys = {
        { "y", "remove", function() done_asking(); ops.remove(p.name) end, role = "urgent" },
        { "esc", "keep it", done_asking },
      },
    }, "remove?")
  end
  if ops.removable_clone(p) then
    marked[p.name] = true
    refresh()
    return asking({
      blocks = {
        { "text", "Remove " .. p.name .. "?", role = "urgent", strong = true },
        { "text", "Deletes its clone:" },
        { "log", lines = { clone_line() } },
        { "text", "It stays declared, but is not installed again by itself: i puts it back.", role = "dim", max = 2 },
      },
      keys = {
        { "y", "remove", function() done_asking(); ops.remove_clone(p.name) end, role = "urgent" },
        { "esc", "keep it", done_asking },
      },
    }, "remove?")
  end
  asking({
    blocks = {
      { "text", p.name .. " is declared in " .. (where or "your config") .. ".", strong = true },
      { "text", "hako never rewrites " .. ((where or "it"):gsub(":%d+$", ""))
        .. ": delete that spec, save, and X cleans the clone up.", max = 3 },
      { "space" },
    },
    keys = {
      { "e", "edit " .. (where or "it"), function() done_asking(); if file then editor_at(file, line) end end },
      { "esc", "back", done_asking },
    },
  }, "remove", "normal")
end

function ask_delete_stray(it)
  marked[it.name] = true
  refresh()
  local size, age = size_of(it.name)
  asking({
    blocks = {
      { "text", "Delete " .. it.name .. "?", role = "urgent", strong = true },
      { "log", lines = { { { "deletes ", "num" }, { util.tilde(it.path) } } } },
      { "facts", { "size", size }, { "changed", age or "…" } },
    },
    keys = {
      { "y", "delete it", function() done_asking(); ops.clean({ it.name }) end, role = "urgent" },
      { "esc", "keep it", done_asking },
    },
  }, "delete?")
end

-- X: every stray the filter shows (or `names`, a group's), after an ask.
function ask_clean(names)
  local want
  if names then
    want = {}
    for _, n in ipairs(names) do want[n] = true end
  else
    want = {}
    for _, n in ipairs(shown_names("stray")) do want[n] = true end
  end
  local list = {}
  for _, s in ipairs(strays()) do
    if want[s.name] then list[#list + 1] = s end
  end
  if #list == 0 then return ranma.notify("hako: no clone shown is undeclared") end
  local lines, total, width = {}, 0, 0
  for _, s in ipairs(list) do width = math.max(width, #s.name) end
  local picked = {}
  for _, s in ipairs(list) do
    marked[s.name] = true
    picked[#picked + 1] = s.name
    local size, age = size_of(s.name)
    total = total + ((sizes[s.name] or {}).kb or 0)
    lines[#lines + 1] = { { s.name .. string.rep(" ", width - #s.name), "strong" },
      { string.format("  %5s  %s", size, age or "") } }
  end
  refresh()
  screen:set { select = list[1].name }
  asking({
    blocks = {
      { "text", "Delete " .. plural(#list, "clone", "clones") .. " no spec declares?", role = "urgent", strong = true },
      { "log", lines = lines },
      { "facts", { "", util.human_kb(total) .. " in all" } },
    },
    keys = {
      { "y", "delete " .. #list, function() done_asking(); ops.clean(picked) end, role = "urgent" },
      { "esc", "keep them", done_asking },
    },
  }, "clean?")
end

function ask_add()
  local dir = state.imports[1]
  local rel = dir and (util.tilde(dir):gsub("^" .. util.tilde(config_dir()):gsub("%p", "%%%0") .. "/", "")) or "lua/plugins"
  asking({
    blocks = {
      { "text", "owner/repo, or a git URL.", strong = true },
      { "text", "Writes " .. rel .. "/<name>.lua with its spec and clones it; ranma reloads once it is in.", role = "dim", max = 2 },
      { "facts", { "writes", rel .. "/<name>.lua" } },
      { "space" },
    },
    input = { prefix = "+", text = "" },
    keys = {
      { "enter", "add", function(_, text)
        done_asking()
        local names, err = ops.add(text)
        if err then ranma.toast("hako add: " .. err, { urgent = true }) end
        if names then last_row = names[1] end
      end },
      { "esc", "cancel", done_asking },
      { "ctrl+u", "clear" },
    },
  }, "add", "accent")
end

function ask_add_list()
  asking({
    blocks = {
      { "text", "A list's URL: one JSON file.", strong = true },
      { "text", "enter fetches it and shows what it holds; nothing is added yet.", role = "dim", max = 2 },
      { "facts", { "then writes", util.tilde(state.lists_file):match("[^/]*$") } },
      { "space" },
    },
    input = { prefix = "+", text = "" },
    keys = {
      { "enter", "fetch", function(_, text)
        local url = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if url == "" then return done_asking() end
        screen:set { status = { "fetching", "accent" } }
        lists.peek(url, function(list, err, body)
          if not screen then return end
          if not list then
            done_asking()
            return ranma.toast("hako: " .. url .. ": " .. tostring(err), { urgent = true })
          end
          local n = #list.plugins
          local add = function()
            done_asking()
            lists.add(url, body)
            last_row = "list:" .. url
            refresh()
            screen:set { select = "list:" .. url }
          end
          -- The official list needs no warning: it is the one somebody reviews.
          if url == lists.OFFICIAL then return add() end
          asking({
            blocks = {
              { "text", "Add the list " .. list.name .. "?", role = "urgent", strong = true },
              { "facts", { "", plural(n, "plugin", "plugins") }, { "", (url:gsub("^https://", "")) } },
              { "text", "Nobody reviews this list. Its plugins are Lua that runs as you: they can read "
                .. "your files and run any program. Add it only if you trust who keeps it.", max = 4 },
            },
            keys = {
              { "y", "add it", add, role = "urgent" },
              { "esc", "cancel", done_asking },
            },
          }, "add list?")
        end)
      end },
      { "esc", "cancel", done_asking },
      { "ctrl+u", "clear" },
    },
  }, "add list", "accent")
end

function ask_remove_list(l)
  local name = l.list and l.list.name or l.url
  local n = l.list and #l.list.plugins
  browse.mark(l.url, true)
  refresh()
  asking({
    blocks = {
      { "text", "Remove " .. name .. "?", role = "urgent", strong = true },
      { "text", (n and ("Its " .. n .. " plugins leave Available. ") or "")
        .. "What you installed from it stays installed, and updates from its own repository.", max = 3 },
      { "facts", { "edits", util.tilde(state.lists_file):match("[^/]*$") } },
    },
    keys = {
      { "y", "remove", function()
        browse.unmark()
        lists.remove(l.url)
        done_asking()
      end, role = "urgent" },
      { "esc", "keep it", function() browse.unmark(); done_asking() end },
    },
  }, "remove?")
end

-- `l`: what updates brought in the last 7 days, over the list.
function show_log()
  local week = os.time() - 7 * 86400
  -- One group per plugin, however many updates it had: its commits
  -- together, newest first, from where the oldest update started to where
  -- the newest ended.
  local by, order = {}, {}
  for _, e in ipairs(ops.history()) do
    if e.time >= week and #e.commits > 0 then
      local g = by[e.name]
      if not g then
        g = { name = e.name, from = e.from, to = e.to, first = e.time, last = e.time, commits = {} }
        by[e.name] = g
        order[#order + 1] = g
      end
      if e.time > g.last then g.to, g.last = e.to, e.time end
      if e.time < g.first then g.from, g.first = e.from, e.time end
      for _, c in ipairs(e.commits) do g.commits[#g.commits + 1] = c end
    end
  end
  local b, plugins = {}, 0
  for _, e in ipairs(order) do
    table.sort(e.commits, function(x, y) return (x.time or 0) > (y.time or 0) end)
    plugins = plugins + 1
    b[#b + 1] = { "heading", e.name, tag = (e.from or ""):sub(1, 7) .. " → " .. (e.to or ""):sub(1, 7), count = #e.commits }
    local p = state.by_name[e.name]
    for _, c in ipairs(e.commits) do
      local stat, width = {}, 0
      for _, f in ipairs(c.files) do width = math.max(width, #f.path) end
      for _, f in ipairs(c.files) do
        stat[#stat + 1] = string.format("%-" .. width .. "s  +%s −%s", f.path, f.add, f.del)
      end
      stat[#stat + 1] = plural(#c.files, "file changed", "files changed")
      local age = util.age(c.time)
      b[#b + 1] = {
        "row", id = e.name .. ":" .. c.hash, name = c.subject, note = c.hash, value = { age, "dim" },
        keys = {
          { "enter", "show", function()
            if p then ranma.action("exec git -C " .. util.quote(p.path) .. " show " .. c.hash) end
          end },
          { "y", "copy hash", function() ranma.copy(c.hash); ranma.notify("copied " .. c.hash) end },
        },
        detail = {
          { "log", lines = stat },
          { "facts", { "", c.hash }, { "by", c.author }, { "", age .. " ago" } },
        },
      }
    end
  end
  if #b == 0 then b[1] = { "text", "No updates in the last 7 days.", role = "dim" } end
  screen:push {
    subtitle = "log · the last 7 days",
    count = plural(plugins, "plugin", "plugins"),
    body = b,
  }
end

-- ---------------------------------------------------------------------------
-- Opening, and coming back after a reload.
-- ---------------------------------------------------------------------------

local function on_query(q)
  q = q or ""
  -- The query a kept screen hands the new Lua is the one its groups were
  -- worked out for: no regrouping for it.
  if q == query and q == (store():get("query") or "") then return refresh() end
  query = q
  regroup((items()))
  refresh()
end

local function forget()
  screen, reason, marked, ask_status, query, show_last, was_running = nil, nil, {}, nil, "", false, false
  shown = {}
  browse.unmark()
  store():set("placed", nil)
  store():set("query", nil)
  store():set("installed_folded", nil)
  ops.forget_results()
end

-- Open the screen, or bring it up to date. opts: reason (said first when
-- it opened by itself), sel (a row to select), query (a filter to open
-- with), quiet (hako's own call: an open screen stays as it is).
function M.open(opts)
  opts = opts or {}
  if opts.reason then reason = opts.reason end
  -- The lists older than hako.check_hours are fetched again as it opens.
  if not opts.quiet then browse.fetch(false, M.changed) end
  if screen then
    -- Asked for again (the key, the palette, the module), it is opened
    -- again: the groups are worked out afresh, and a run that has ended is
    -- forgotten. hako's own calls leave it as it is.
    if not opts.quiet then
      if not opts.reason then reason = nil end
      if not ops.running() then
        ops.forget_results()
        show_last = false
      end
      regroup((items()))
    end
    refresh()
    if opts.sel then screen:set { select = opts.sel } end
    return
  end
  -- A screen ranma kept over the reload is this one's to take back, as it
  -- was: its groups, its filter, the outcomes on its rows.
  local kept = has("screen.keep") and ranma.screen_kept("hako")
  if kept then
    query = store():get("query") or ""
    local last = ops.last_run()
    show_last = last ~= nil and os.time() - last.at < 60
  else
    ops.forget_results()
    ops.forget_last_run()
    query = opts.query or ""
    marked, show_last = {}, false
    prune_ages()
    regroup((items()))
  end
  was_running = ops.running() ~= nil
  local b, count = body()
  local t = {
    title = "hako", chip = "HAKO", options = true, group = "hako", detail = 6,
    filter = "plugin",
    on_query = on_query,
    query = (query ~= "" and not kept) and query or nil,
    count = count,
    status = status(),
    keys = screen_keys(),
    card = CARD,
    body = b,
    empty = "no plugins: declare some in require(\"hako\").setup",
    on_close = forget,
  }
  if has("screen.keep") then
    t.id = "hako"
    t.keep = true
  end
  screen = ranma.screen(rule_fields(t))
  clears = pcall(screen.set, screen, { status = status() or false })
  -- A fresh screen starts on its first row, as drawn, not on the heading
  -- above it.
  local first
  if not kept then
    for _, blk in ipairs(b) do
      if blk[1] == "row" then
        first = blk.id
        break
      end
    end
  end
  local sel = opts.sel or first
  if sel then screen:set { select = sel } end
end

-- The palette's way into the asks: open the screen, then ask.
function M.sync()
  M.open()
  sync_ask()
end

function M.clean()
  M.open()
  ask_clean()
end

function M.remove(name)
  local p = state.by_name[name or ""]
  if not p then return ranma.toast("hako remove: no plugin `" .. tostring(name) .. "`") end
  M.open({ sel = p.name })
  ask_remove(p)
end

function M.log()
  M.open()
  show_log()
end

-- What the lists offer: the screen on Available, opened. (B is gone: the
-- lists' plugins are groups of the one list.)
function M.browse()
  M.open({ sel = "g:Available" })
end

-- hako is about to reload ranma. A ranma that keeps screens over a reload
-- keeps this one: say on the rule what is happening. An older one closes
-- it: leave a note to open it again on the same row.
function M.before_reload()
  if not screen then return end
  if has("screen.keep") then
    local last = ops.last_run()
    if last and has("screen.rule") then
      screen:set { rule = { { last.done .. " done", "normal" }, { " · ", "dim" }, { "reloading ranma", "dim" } }, rule_keys = {} }
    end
    return
  end
  store():set("reopen", { sel = last_row })
end

-- After a load: take back the screen ranma kept, or (on an older ranma)
-- open again if a reload of hako's closed it.
function M.after_load()
  util.later(function()
    if has("screen.keep") then
      if ranma.screen_kept("hako") then M.open({ quiet = true }) end
      store():set("reopen", nil)
      return
    end
    local again = store():get("reopen")
    if not again then return end
    store():set("reopen", nil)
    M.open({ sel = again.sel })
  end)
end

-- "leader L": the key `setup` bound to open the screen, as the toast names it.
function M.key_name()
  local k = state.key
  if not k then return nil end
  local letter = k:match("^shift%+(%a)$")
  return "leader " .. (letter and letter:upper() or k)
end

-- The bar module: nothing to say takes no room.
function M.module()
  local run = ops.running()
  local narrow = (ranma.client().cols or 80) < 80
  if run then
    local c = ops.counts()
    local n = c.running + c.queued + c.cancelling
    return { text = narrow and ("● " .. n) or ("● " .. plural(n, "task", "tasks")), style = "accent" }
  end
  local failed = #state.spec_errors
  for _, p in ipairs(state.plugins) do
    if ops.failures()[p.name] or #p.errors > 0 then failed = failed + 1 end
  end
  local ups = 0
  for _, u in pairs(ops.updates()) do
    if u.n and u.n > 0 then ups = ups + 1 end
  end
  if failed > 0 then
    local up = ups > 0 and (narrow and (" ↑" .. ups) or (" ↑ " .. ups)) or ""
    return { text = (narrow and ("✗" .. failed) or ("✗ " .. failed .. " failed")) .. up, style = "urgent" }
  end
  if ups > 0 then
    return { text = narrow and ("↑" .. ups) or ("↑ " .. plural(ups, "update", "updates")), style = "accent" }
  end
  return nil
end

-- The added plugin is no longer new once it is installed.
function M.forget_added()
  local added = store():get("added")
  if not added then return end
  if type(added) == "table" then
    for name in pairs(added) do
      local p = state.by_name[name]
      if p and p.installed then added[name] = nil end
    end
    if next(added) == nil then store():set("added", nil) else store():set("added", added) end
  else
    local p = state.by_name[added]
    if p and p.installed then store():set("added", nil) end
  end
end

return M
