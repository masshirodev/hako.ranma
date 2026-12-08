-- The screen's filter words, with plain Lua: lua5.4 tests/filter.lua
package.path = "lua/?.lua;" .. package.path
local filter = require("hako.filter")

local fails = 0
local function check(what, got, want)
  if got ~= want then
    fails = fails + 1
    print("FAIL: " .. what .. ": got " .. tostring(got) .. ", want " .. tostring(want))
  end
end

local history = { hay = "history.ranma search the scrollback masshirodev", states = { updates = true },
  tags = { "search", "Git" }, from = { "official" } }
local yuzu = { hay = "yuzu-tabs.ranma tabs for panes yuzu", states = {}, tags = { "panes" }, from = { "yuzu" } }
local stray = { hay = "old.ranma", states = { stray = true } }

local function m(item, q) return filter.matches(item, filter.parse(q)) end

check("an empty query matches", m(stray, ""), true)
check("an empty query is empty", filter.parse("  ").empty, true)
check("a state word", m(history, "updates"), true)
check("a state the row is not in", m(yuzu, "updates"), false)
check("a row without states", m({ hay = "x" }, "failed"), false)
check("a tag, case ignored", m(history, "#git"), true)
check("a tag it lacks", m(yuzu, "#git"), false)
check("a bare # is a word", filter.parse("#").words[1], "#")
check("from: a list's word", m(yuzu, "from:yuzu"), true)
check("from: a prefix", m(history, "from:off"), true)
check("from: another list", m(history, "from:yuzu"), false)
check("a name word", m(history, "scroll"), true)
check("words add up", m(history, "updates #git search"), true)
check("one word failing fails", m(history, "updates #git nope"), false)
check("the slug of the official list", filter.slug("ranma plugins", true), "official")
check("the slug of another", filter.slug("Yuzu's plugins", false), "yuzu")
check("every state is a state word", #filter.parse(table.concat(filter.STATES, " ")).states, #filter.STATES)

if fails > 0 then os.exit(1) end
print("filter: ok")
