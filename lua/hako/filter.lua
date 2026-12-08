-- The screen's one filter line: words that add up. A state word (failed,
-- updates, …) keeps the rows in that state, #tag the plugins a list tags so,
-- from:list the plugins a list names, and any other word the rows whose
-- name, description or author holds it. Every word has to hold. Pure, so
-- tests/filter.lua runs it with plain Lua.
local M = {}

M.STATES = { "failed", "updates", "missing", "off", "slow", "local", "pinned", "stray", "working" }

local is_state = {}
for _, s in ipairs(M.STATES) do is_state[s] = true end

-- The query in parts: { states, tags, from, words }, every one lower case.
function M.parse(q)
  local f = { states = {}, tags = {}, from = {}, words = {} }
  for w in (q or ""):lower():gmatch("%S+") do
    if w:sub(1, 1) == "#" and #w > 1 then
      f.tags[#f.tags + 1] = w:sub(2)
    elseif w:sub(1, 5) == "from:" and #w > 5 then
      f.from[#f.from + 1] = w:sub(6)
    elseif is_state[w] then
      f.states[#f.states + 1] = w
    else
      f.words[#f.words + 1] = w
    end
  end
  f.empty = #f.states + #f.tags + #f.from + #f.words == 0
  return f
end

-- A list's word for from:: `official` for the official list, else the
-- first word of its name ("yuzu's plugins" is from:yuzu).
function M.slug(name, official)
  if official then return "official" end
  return ((name or ""):lower():match("[%w%-]+") or "")
end

local function any(list, pred)
  for _, v in ipairs(list or {}) do
    if pred(v) then return true end
  end
  return false
end

-- Whether a row matches. `item`: { hay = "name description author",
-- states = { failed = true, ... }, tags = { "git" }, from = { "official" } }.
function M.matches(item, f)
  for _, s in ipairs(f.states) do
    if not (item.states and item.states[s]) then return false end
  end
  for _, t in ipairs(f.tags) do
    if not any(item.tags, function(x) return x:lower() == t end) then return false end
  end
  for _, l in ipairs(f.from) do
    if not any(item.from, function(x) return x:sub(1, #l) == l end) then return false end
  end
  local hay = (item.hay or ""):lower()
  for _, w in ipairs(f.words) do
    if not hay:find(w, 1, true) then return false end
  end
  return true
end

return M
