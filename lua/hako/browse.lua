-- What the lists hold, as the last groups of hako's one list: Available (a
-- list's plugins nothing declares), Needs a newer ranma, and Lists. From the
-- handoffs PLUGIN_BROWSER.md and HAKO_REWORK; doc/SCREEN.md is the account.
local util = require("hako.util")
local state = require("hako.state")
local lists = require("hako.lists")

local M = {}

local filter = require("hako.filter")

local marked = {}  -- list urls an ask would delete: the `deletes` mark
local fetching = 0 -- lists being fetched in this run, for the status

-- ---------------------------------------------------------------------------
-- What is in Browse. Pure but for reading the lists' copies and the specs.
-- ---------------------------------------------------------------------------

-- The lists the user has, each with its copy (or none): { url, on, added,
-- official, list, status }.
function M.lists()
  local out = {}
  for _, l in ipairs(lists.read_config()) do
    l.official = l.url == lists.OFFICIAL
    l.list = lists.cached(l.url)
    l.status = lists.status(l.url)
    out[#out + 1] = l
  end
  return out
end

local function list_name(l)
  return l.list and l.list.name or (l.official and "ranma plugins") or (l.url:gsub("^%a+://", ""))
end

-- Every plugin of the lists that are on, once each: the first list to name
-- one (the official list comes first) says what it is; `from` is every list
-- that names it.
function M.entries(ls)
  local out, by = {}, {}
  for _, l in ipairs(ls) do
    if l.on and l.list then
      for _, p in ipairs(l.list.plugins) do
        local k = lists.key(p.repo)
        local e = by[k]
        if not e then
          e = util.merge(p, {})
          e.from, e.official = {}, false
          by[k] = e
          out[#out + 1] = e
        end
        e.from[#e.from + 1] = list_name(l)
        e.from_slugs = e.from_slugs or {}
        e.from_slugs[#e.from_slugs + 1] = filter.slug(list_name(l), l.official)
        e.official = e.official or l.official
      end
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

-- The declared plugin an entry is, if it is declared.
function M.declared(e)
  local k = lists.key(e.repo)
  for _, p in ipairs(state.plugins) do
    if (p.url and lists.key(p.url) == k) or (not p.url and p.name == e.name) then return p end
  end
  return state.by_name[e.name]
end

-- What an entry is to the user: "inst", "decl", "newer" or "avail".
function M.state_of(e, p)
  if p then return p.installed and "inst" or "decl" end
  if e.ranma and lists.older(ranma.version or "0.0.0", e.ranma) then return "newer" end
  return "avail"
end

-- The tags of every entry, most used first: what an empty filter suggests.
function M.tags(es)
  local n = {}
  for _, e in ipairs(es) do
    for _, t in ipairs(e.tags) do n[t] = (n[t] or 0) + 1 end
  end
  local out = {}
  for t in pairs(n) do out[#out + 1] = t end
  table.sort(out, function(a, b) return n[a] ~= n[b] and n[a] > n[b] or a < b end)
  for i, t in ipairs(out) do out[i] = "#" .. t end
  return out
end

-- A list of what is not nil: details and facts with optional parts.
local function C(...)
  local t = {}
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if v ~= nil then t[#t + 1] = v end
  end
  return t
end

local function joined(names)
  if #names == 2 then return names[1] .. " and " .. names[2] end
  return table.concat(names, ", ")
end

-- ---------------------------------------------------------------------------
-- Rows.
-- ---------------------------------------------------------------------------

-- What a plugin says, then where it came from and what it needs; `lead` (a
-- state the row is in) comes first, and the description gives up a line.
local function plugin_detail(e, lead)
  local d = {}
  if lead then d[#d + 1] = lead end
  d[#d + 1] = { "text", e.description, max = lead and 1 or 2 }
  local from = { "facts", { "from", joined(e.from) } }
  if not e.official then from[#from + 1] = { "", "nobody reviews it", role = "accent" } end
  d[#d + 1] = from
  -- What it needs: programs, and a ranma at least so new when it says so.
  local newer = e.ranma and lists.older(ranma.version or "0.0.0", e.ranma)
  local role, strong = newer and "accent" or nil, newer or nil
  if #e.needs > 0 then
    d[#d + 1] = C("facts", { "needs", table.concat(e.needs, ", ") },
      e.ranma and { "ranma", e.ranma .. " or newer", role = role, strong = strong } or nil)
  elseif e.ranma then
    d[#d + 1] = { "facts", { "needs", "ranma " .. e.ranma .. " or newer", role = role, strong = strong } }
  end
  d[#d + 1] = { "facts", { "", e.repo }, { "by", e.author } }
  if #e.tags > 0 then d[#d + 1] = { "facts", { "tags", table.concat(e.tags, ", ") } } end
  return d
end

-- The entry a declared plugin is in the lists, if one is: its tags,
-- description and lists, for the filter and the detail.
function M.entry_for(p, es)
  for _, e in ipairs(es) do
    local k = lists.key(e.repo)
    if (p.url and lists.key(p.url) == k) or (not p.url and p.name == e.name) then return e end
  end
  return nil
end

-- What the filter reads of an entry.
function M.filter_item(e)
  local from = {}
  for _, f in ipairs(e.from_slugs or {}) do from[#from + 1] = f end
  return { hay = e.name .. " " .. (e.description or "") .. " " .. (e.author or ""), states = {},
    tags = e.tags, from = from }
end

-- A list's plugin nothing declares: Available, or Needs a newer ranma.
-- Returns the group, the row and what the filter reads.
local function entry_row(ctx, e)
  local st = M.state_of(e, nil)
  local row = { "row", id = e.name, name = e.name, note = e.description }
  if ctx.added(e.name) then
    row.mark = { "new", "accent" }
  elseif not e.official then
    row.mark = { "unreviewed", "accent" }
  end
  local group
  if st == "newer" then
    group = "Needs a newer ranma"
    row.value = { "needs " .. e.ranma, "dim" }
    row.keys = {}
    row.detail = plugin_detail(e, { "text", "Needs ranma " .. e.ranma .. "; this one is " .. (ranma.version or "?") .. ".", role = "accent", max = 1 })
  else
    group = "Available"
    row.keys = { { "i", "install", ctx.on(e.name, function() ctx.install_entry(e) end), all = { "I", ctx.on(e.name, function() ctx.install_shown() end) } } }
    row.detail = plugin_detail(e)
  end
  local web = util.web_url(e.repo)
  if web then row.keys[#row.keys + 1] = { "w", "web", ctx.on(e.name, function() util.open_url(web) end) } end
  return group, row, M.filter_item(e)
end

local function ago(t)
  return t and (util.age(t) .. " ago") or "never"
end

local function list_row(ctx, l)
  local name = list_name(l)
  local id = "list:" .. l.url
  local row = { "row", id = id, name = name, note = (l.url:gsub("^https://", "")) }
  if l.official then row.mark = { "official", "dim" } end
  if marked[l.url] then row.mark = { "deletes", "urgent" } end
  local turn = { "t", l.on and "turn off" or "turn on", ctx.on(id, function() ctx.toggle(l) end) }
  local add = { "a", "add a list", ctx.on(id, function() ctx.ask_add_list() end) }
  row.keys = l.official and { turn, add } or { turn, { "x", "remove", ctx.on(id, function() ctx.ask_remove(l) end) }, add }
  local url = { "facts", { "", l.url } }
  local who = l.official
    and { "text", "The official list: reviewed before a plugin goes on it. t turns it off; it can't be removed.", role = "dim", max = 2 }
    or { "text", "Nobody reviews this list: read a plugin's code before you install it.", role = "accent", max = 2 }
  local s = l.status
  local n = l.list and #l.list.plugins
  if s.since then
    local secs = os.time() - s.since
    row.value = { text = "fetch", time = string.format("%d:%02d", secs // 60, secs % 60) }
    row.keys = {}
    row.detail = {
      { "log", lines = { { { "$ curl -fsSL --max-time 10", "strong" } }, "  " .. l.url:gsub("^https://", "") } },
      { "facts", { "", l.list and "fetching again" or "first fetch" }, { "then", "every " .. (ranma.get("hako.check_hours") or 6) .. " hours" } },
    }
  elseif not l.on then
    row.value = { "– off", "dim" }
    row.detail = {
      { "text", "Off: its plugins are not listed. t turns it on again.", max = 2 },
      { "facts", { "", n and (n .. " plugins") or "no copy" }, { "fetched", ago(l.list and l.list.fetched_at) } },
      url,
    }
  elseif s.error and l.list then
    row.value = { "✗ " .. util.age(l.list.fetched_at) .. " old", "accent" }
    row.detail = {
      { "log", lines = { { { s.error, "strong" } } } },
      { "text", "Showing its copy from " .. ago(l.list.fetched_at) .. " (" .. n .. " plugins). f tries again.", max = 2 },
      { "facts", { "tried", ago(s.tried_at) }, { "fetched", ago(l.list.fetched_at) } },
      url,
    }
  elseif s.error or not l.list then
    row.value = { s.error and "✗ no copy" or "not fetched", s.error and "urgent" or "dim" }
    row.detail = C(
      s.error and { "log", lines = { { { s.error, "strong" } } } } or nil,
      { "text", "Never fetched, so none of its plugins show. f tries again"
        .. (l.official and "." or "; x removes it."), max = 2 },
      C("facts", { "tried", ago(s.tried_at) }, l.added and { "added", ago(l.added) } or nil),
      url
    )
  else
    row.value = { n .. " plugins", "dim" }
    row.detail = {
      who,
      C("facts", { "", n .. " plugins" }, { "fetched", ago(l.list.fetched_at) }, l.added and { "added", ago(l.added) } or nil),
      url,
    }
  end
  return row
end

-- A list needs the user when it failed, or is fetched for the first time.
local function needs_you(l)
  return (l.status.since and not l.list) or (l.status.error ~= nil and l.on)
end

-- The rows the lists bring, as { group, row, item, entry }: their plugins
-- nothing declares, then the lists. A row whose plugin has since been
-- declared (installed from here) is the screen's own, by the same id.
function M.items(ctx, ls, es)
  local out = {}
  for _, e in ipairs(es) do
    if not M.declared(e) then
      local group, row, item = entry_row(ctx, e)
      out[#out + 1] = { group = group, row = row, item = item, entry = e }
    end
  end
  for _, l in ipairs(ls) do
    local row = list_row(ctx, l)
    out[#out + 1] = { group = "Lists", row = row, list = l,
      item = { hay = list_name(l), states = needs_you(l) and { failed = true } or {}, lists = true } }
  end
  return out
end

-- How many lists are being fetched, and how many on failed: the Lists
-- heading says so.
function M.fetching()
  return fetching
end

function M.failed(ls)
  local n = 0
  for _, l in ipairs(ls) do if l.on and l.status.error then n = n + 1 end end
  return n
end

function M.mark(url, on)
  marked[url] = on or nil
end

function M.unmark()
  marked = {}
end

-- Fetch the lists that are on and due (or all of them, `all`).
function M.fetch(all, changed)
  local urls = {}
  for _, l in ipairs(lists.read_config()) do
    if l.on and (all or lists.due(l.url)) then urls[#urls + 1] = l.url end
  end
  if #urls == 0 then return false end
  fetching = #urls
  lists.fetch(urls, changed, function()
    fetching = 0
    changed()
  end)
  return true
end

-- How many plugins Browse holds that are not declared, and from how many
-- lists: the installed view's last line.
function M.more()
  local ls = M.lists()
  local n, from = 0, 0
  for _, l in ipairs(ls) do if l.on and l.list then from = from + 1 end end
  for _, e in ipairs(M.entries(ls)) do
    if not M.declared(e) then n = n + 1 end
  end
  return n, from
end

return M
