# hako

箱, a box: a plugin manager for [ranma](https://github.com/masshirodev/ranma),
the terminal tiling window manager. It is shaped like
[lazy.nvim](https://github.com/folke/lazy.nvim): plugins are declared as specs
in Lua, a lockfile pins each to a commit, and one place shows them all and
installs, updates, cleans and restores them.

It does **not** lazy-load. ranma makes binds only while its configuration
loads, and a ranma plugin loads in about a millisecond, so there is nothing to
put off and nothing to gain. lazy.nvim's `event`, `cmd`, `ft` and `lazy` fields
are refused by name rather than ignored.

Needs a ranma with `ranma.packadd` (2026-10-10 or later) and `git`; a ranma
from later that day installs hako by itself. The screen as described here
wants the ranma release after 0.5.0; with an older one it does without what
that brought (see "Using it"). hako fetches plugin lists with `curl`.

**Finding plugins**: the last groups of hako's screen are the plugins of the
[official list](https://github.com/masshirodev/ranma-plugins) and of any list
you add, and `i` installs one. See [Plugin lists](#plugin-lists).

## Install

**ranma installs hako itself** (from 2026-10-10): its first start clones this
repository into `~/.local/share/ranma/hako/hako.ranma` and reloads, and from
then on `require("hako")` loads it. With nothing in your `init.lua`, hako runs
with the default specs, itself and `{ import = "plugins" }`, so a plugin is
one file in `~/.config/ranma/lua/plugins/`:

```lua
-- ~/.config/ranma/lua/plugins/history.lua
return { "masshirodev/history.ranma" }
```

Every file there must `return` a spec. `lua/plugins/` is not ranma's
`plugin/`, one letter away: Lua that only configures ranma (binds, hooks,
`ranma.layout`) goes in `~/.config/ranma/plugin/`, which ranma runs itself. A
file in the spec folder that returns nothing is an error saying so. The name
is lazy.nvim's; `{ import = "specs" }` reads `lua/specs/` instead, for a
folder that cannot be mistaken for `plugin/`.

To choose the specs or the lockfile yourself, call `setup` in `init.lua`,
which replaces the default list:

```lua
require("hako").setup({
  "masshirodev/hako.ranma",          -- so hako updates itself
  { import = "plugins" },            -- one file per plugin, in lua/plugins/
}, { lockfile = "~/.config/ranma/hako-lock.json" })
```

`ranma.set { plugin_manager = "none" }` leaves hako out (ranma's `doc/CONFIG.md`,
"Plugins"). Settings and binds after the `setup` call see the plugins it
loaded.

An older ranma (before 2026-10-10, with `ranma.packadd` but no
`plugin_manager` setting) needs the bootstrap at the top of `init.lua`
instead:

```lua
local hako = (os.getenv("XDG_DATA_HOME") or (os.getenv("HOME") .. "/.local/share")) .. "/ranma/hako/hako.ranma"
if ranma.packadd(hako) then
  require("hako").setup({ "masshirodev/hako.ranma", { import = "plugins" } })
else
  ranma.defer(0, function()
    ranma.spawn({ "git", "clone", "--filter=blob:none", "https://github.com/masshirodev/hako.ranma", hako }, {
      on_exit = function(r)
        if r.code == 0 then ranma.action("reload_config")
        else ranma.toast("hako: clone failed: " .. (r.stderr or ""), { urgent = true }) end
      end,
    })
  end)
end
```

**hako installs itself; the plugins wait for you.** A plugin that is declared
and not installed is not cloned until you ask: a toast says how many are
missing, and on the screen they wait under *Not installed*, where `i` installs
one and `I` all of them (or `hako install`, or `S`). Adding one with `a` or
`hako add` is asking, so that one installs. An install a reload stops partway
is picked up again by the next load. To have every declared plugin installed
by itself, as lazy.nvim does, set
`ranma.set { hako = { install_missing = true } }`; for one plugin, give its
spec `install = true`.

## Specs

Three ways to declare a plugin, mixed as you like:

```lua
-- 1. In setup's list
require("hako").setup({
  "masshirodev/history.ranma",
  { "masshirodev/compose.ranma", opts = { keep = 30 } },
  { dir = "~/projects/agents.ranma" },
  { import = "plugins" },
})

-- 2. A file of its own: ~/.config/ranma/lua/plugins/compose.lua
return { "masshirodev/compose.ranma", opts = { keep = 30, submit = false } }

-- 3. A plain `git clone` into ~/.config/ranma/pack/*/start/: ranma loads it
--    by itself; hako lists it as not managed and leaves it alone.
```

A plugin declared in two places is one plugin: its fields merge, `opts`
deeply, as lazy.nvim does.

| Field | |
| --- | --- |
| `[1]` | `owner/repo` on GitHub, a URL (`https://`, `file://`, `git@…`), or an absolute path to clone from. |
| `dir` | A checkout of your own, loaded from where it is. hako never clones, fetches or deletes it. |
| `url`, `name` | The source and the directory name, when `[1]` does not say them. |
| `opts` | A table (or a function of the plugin returning one) given to `ranma.set { <main> = opts }` after the plugin loads: a ranma plugin's settings are options in its own group. |
| `main` | That group: by default the name without `.ranma` (`history.ranma` → `history`). |
| `config` | `function(plugin, opts)`, run after it loads, instead of the `ranma.set`. |
| `init` | `function(plugin)`, run before it loads. |
| `keys` | Binds made with it: `{ { "g h", fn_or_action, desc = "…", global = false, exit = true, group = "…" } }`. Made at load, like any bind; nothing waits for them. |
| `dependencies` | Specs (or names) loaded before it. |
| `priority` | Higher loads earlier (default 50), dependencies still first. |
| `enabled` | `false` (or a function returning it): as if not declared. Not installed, not loaded, and `clean` deletes it. |
| `cond` | `false`: installed and updated, not loaded. |
| `branch`, `tag`, `commit` | What to follow. A `tag` or a `commit` pins it. |
| `pin` | `true`: never updated (checks still count what it misses). |
| `install` | `true`: installed once without asking, as if `hako.install_missing` were on for this one until it lands (at most one try an hour, so an offline box is not told on every reload). Once it has landed, `x` on the screen deletes it without touching the spec, and it is not installed again by itself; `i` puts it back. The mark is in hako's store, per machine. ranma's default setup declares [mobile.ranma](https://github.com/masshirodev/mobile.ranma) this way. |
| `build` | A shell command run in its directory, or `function(plugin)`, after install and update. |

Anything else is an error naming the field, the spec and the file it is in;
that spec is dropped and the rest load. A plugin that fails to load is dropped
whole (ranma's own rule for plugins), and hako lists the error.

## Using it

**The screen**: `leader L` (or `hako` in the palette, or a click on the bar
module) opens one list of every plugin, and of what the plugin lists offer,
in groups by what needs you: Failed, Updates, Not installed, Not in spec,
Installed, Not managed, then Available, Needs a newer ranma and Lists, which
start folded (`enter` on a heading folds or opens it). Each row says how old
its commit is, or `slow 4.1ms` when it loads slowly.

`/` filters by name, by state (`failed updates missing off slow local pinned
stray working`), by `#tag` and by `from:list`, and the words add up:
`/updates #git`. Keys act on the selected row (or a heading's group), and
their capital on every row the filter shows: `u/U` update, `i/I` install,
`x/X` remove (strays, for `X`), `r/R` restore, `c/C` cancel a job or the
whole run. Then `S` sync, `f` check (and fetch the lists), `a` add, `l` the
log, `e` the error's file, `w` the repository's page, `t` a list off or on,
`o` the plugin's options.

Keys never wait for each other: every key starts its jobs at once, four at a
time (`hako.concurrency`), one per plugin, with the run said on the rule
above the keys (`4 running · 1 queued`). ranma reloads once when they are all
done, and the screen stays open through the reload, rows where they were.
Nothing is deleted on one key: `x`, `X` and a cleaning `S` ask, and only `y`
answers. `doc/SCREEN.md` is the account.

The palette (leader `:`) has `hako` too:

| | |
| --- | --- |
| `hako` | The screen. |
| `hako install [name...]` | Clone what is declared and missing (or one or more space-separated names). By itself only with `hako.install_missing`. |
| `hako update [name...]` | Fetch, fast-forward, run `build`, lock where each landed, reload once when all have. A plugin whose upstream history was rewritten (no fast-forward reaches it) is moved to upstream (`✓ rewritten`), unless its files were edited in the clone. |
| `hako check [name...]` | Fetch and count the new commits, changing nothing. Also every few hours on its own. |
| `hako sync` | Install and update; asks first if it would clean. |
| `hako restore [name...]` | Back to the lockfile's commits. |
| `hako clean` | Delete clones no spec declares (asks first). |
| `hako add [repo...]` | Write `lua/plugins/<name>.lua` with the spec and clone it; ranma reloads once it is in. Accepts several repos separated by spaces. |
| `hako remove name` | For a plugin declared in a file of its own: delete the file and the clone (it asks first). Declared anywhere else, it says where. |
| `hako log name` | The commits an update would bring, or the latest ones. |

From Lua (a bind, `ranma lua`): `require("hako").open()`, `.browse()` (the
screen on Available), `.update()`,
`.check()`, `.install()`, `.restore()` (which accept a single name, a space-separated string, or a list/table of names), and `.sync()`, `.clean()`, `.log()`
(which open the screen to ask or show).

**The bar.** A module named `hako`, placed like any other
(`ranma.bar { right = { "hako", "clock" } }`), says nothing when there is
nothing to say, `↑ 3 updates` after a check finds some, `✗ 1 failed ↑ 3` when a
plugin failed, and `● 5 tasks` while a run goes; on a narrow terminal `↑3`.
A click opens the screen.

**The toast.** Once per check that finds new commits: `3 plugins have
updates: history, compose and marks. leader L shows them; checked 16:30`.

**With an older ranma** (0.5.0 or before) the screen closes at each reload
and opens again after, each plugin that lands reloads ranma, and headings do
not fold: hako asks `ranma.has` and does without (`doc/SCREEN.md`, "On an
older ranma").

## Plugin lists

The screen's last groups are what the plugin lists offer: Available (what
no spec declares yet), Needs a newer ranma, and the Lists themselves.
`i` on an available plugin writes its spec file (in `lua/plugins/`, as `a`
writes, saying which list it came from) and clones it there and then, in its
row. `/#git` or `/from:official` narrows them as it narrows the rest, and
`I` installs every one shown. `require("hako").browse()` opens the screen on
Available.

A **plugin list** is one JSON file at a URL. The official one is
[masshirodev/ranma-plugins](https://github.com/masshirodev/ranma-plugins),
reviewed before a plugin goes on it. Anyone can publish another: `a` on a
list's row adds one by its URL, after showing what it holds and asking (`y`),
since nobody reviews it and its plugins run as you. `t` turns a list off or
on, `x` removes one (the official list turns off, it is never removed), `f`
fetches every list again. Plugins from a list that is not the official one
are marked `unreviewed`.

[`doc/LISTS.md`](doc/LISTS.md) is the format and what hako does with lists;
[`doc/SCREEN.md`](doc/SCREEN.md) the screen.

## Settings

`setup(specs, opts)`:

| | |
| --- | --- |
| `root` | Where clones go. Default `$XDG_DATA_HOME/ranma/hako`. |
| `lockfile` | Default `<config dir>/hako-lock.json`. Point it into your dotfiles to make another machine the same: `lockfile = "~/.config/myconf/ranma/hako-lock.json"`. |
| `lists` | Which plugin lists the screen offers plugins from. Default `<config dir>/hako-lists.json`, written only when you change one; dotfiles again. |
| `key` | The WM-mode key that opens the screen. Default `"shift+l"` (`leader L`); `false` binds nothing. |

The rest are ranma options, in the settings panel under `hako`:
`hako.install_missing` (off: install only what you pick), `hako.check`,
`hako.check_hours` (6; also how old a plugin list gets before hako fetches
it again), `hako.notify`, `hako.concurrency` (4 jobs at once).

## The lockfile

```json
{
  "compose.ranma": { "branch": "main", "commit": "4f1c2a9…" },
  "history.ranma": { "branch": "main", "commit": "b03e77d…" }
}
```

Sorted, one plugin a line, so its diff reads as what changed. A fresh install
checks out the locked commit; `update` moves it; `restore` goes back to it.

## Tests

`tests/e2e.sh` runs a private, headless ranma (its own sockets, state and
config, in a tmux server of its own) against plugins cloned from local
repositories: install, opts, dependencies, enabled, a failing plugin, a
refused field, check, update, restore, clean and add, then the screen through
tmux keys: groups and states, the bar module, a state word in the filter,
the add ask, a sync that asks before deleting and takes only `y`, the log
with `esc` back, `esc` clearing a typed filter, and the lists' groups with
local `file://` lists: a `#tag` filter, `I` installing every plugin shown,
the screen kept over the reload, adding a list (the warning, only `y`), a
list that fails keeping its copy, removing one. The lists' files sit in a
directory deep enough that their URLs share their first 120 characters, so
two lists with alike URLs keeping copies of their own is tested on every run. Then the queue: a second job
on one plugin waiting, `C` stopping the running one and dropping the
waiting one, and two updates ending in one reload. Steps that need a newer
ranma ask `ranma.has` and are skipped on an older one.
`lua5.4 tests/filter.lua` tests the filter's words with plain Lua. Its data directory is its own, with this checkout as the hako
there, so it never tests the hako ranma cloned.
`SHOW=1 tests/e2e.sh` prints the screen as it is drawn.

A run's scratch (`hako-e2e.<pid>.XXXXXX`, with the runtime directory inside
it, or in `/tmp/hako-rt.<pid>.XXXXXX` when that path would make the socket
too long) goes under `TMPDIR`, `/tmp` when unset, and its tmux server is named
after it. It is removed on exit and on `HUP`, `INT` and `TERM`. A runner killed
with `SIGKILL` (a tool's timeout) cleans up nothing, so every run starts by
sweeping what dead runs left: their tmux server, every process whose
`XDG_RUNTIME_DIR` is their runtime directory (the ranma server and what it
spawned), and their directories. A run is dead when the pid in its name is
gone, or now belongs to a process started at another time than the one its
`owner` file records; a live run's leftovers are never touched, so two runs at
once are safe, and a directory `KEEP=1` kept is left for you to remove. Runs
from before the sweep named their directories without a pid; it lists those
and leaves them.

CI (`.github/workflows/ci.yml`) runs it against the latest ranma release on
every push to `main` and every pull request.

## License

MIT or Apache-2.0, as ranma.
