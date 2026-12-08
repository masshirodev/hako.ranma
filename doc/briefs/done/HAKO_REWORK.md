# Brief: a hako screen that keeps up (hako)

For Claude Design.

```
Repository: https://github.com/masshirodev/hako.ranma (public). It's my
repository and my GitHub account is connected to claude.ai, so attach it to
this session yourself with read-only access (you never need to write to it),
then make a shallow clone and read the code. A plain `git clone` or `gh` has
no credentials here, so don't start there. If attaching is refused, ask me
once to approve it rather than designing from this brief alone, and ask me
for the files only if that fails too.
```

The same goes for <https://github.com/masshirodev/ranma> (public, also
mine), which draws every screen.

Read, in hako.ranma:

- `doc/SCREEN.md`: the screen as it is today, every section, state and key,
  and where it departs from its two earlier handoffs.
- `doc/DESIGN.md` and `README.md` ("Using it").
- `lua/hako/screen.lua` (the screen), `lua/hako/ops.lua` (what runs in the
  background, and when ranma reloads), `lua/hako/browse.lua` (Browse).
- `doc/handoffs/PLUGIN_BROWSER_MOCK.txt` and `doc/briefs/done/PLUGIN_BROWSER.md`:
  the last design and the brief it answered. Match their look unless this
  brief says otherwise.

And in ranma:

- `doc/handoffs/PLUGIN_MANAGER.md` with `PLUGIN_MANAGER_MOCK.txt` and
  `PLUGIN_MANAGER_screen.js`: the first handoff for this screen.
- `doc/CONFIG.md`, "Screens — `ranma.screen { ... }`": the blocks a screen is
  made of. `assets/ranma.d.lua` is the whole Lua API.

Nothing in this brief is built.

## The problem

hako is ranma's plugin manager: it installs, updates, restores and removes
ranma's Lua plugins, and its screen (`leader L`) is where you do all of that.
It was designed when there were a handful of plugins. The owner now has 34
installed, and using the screen has become a chore. In their words: it is
clunky, it refreshes every time something finishes, you can't use it while
it is doing anything, and now that the list is long it is hard to find
anything.

Each of those has a cause in the code, and the design has to answer all of
them:

1. **It refreshes every time something is done.** Every install, update,
   restore or remove that changes what loads ends in a full ranma config
   reload (`reload()` in `ops.lua`). A reload throws away all of a plugin's
   Lua, hako's screen with it, so the screen closes and hako opens it again
   on the row a key last acted on (`before_reload` / `after_load` in
   `screen.lua`). ranma also watches every plugin's folder and reloads by
   itself when one changes, which an update's fast-forward does mid-run. To
   the user the screen blinks shut, comes back, and their place, scroll and
   selection may be gone. At the end of a run every row also jumps to its new
   section at once.
2. **You can't use it while it is doing anything.** hako does one run at a
   time (`run()` in `ops.lua`): while an update of three plugins goes, `i`
   on a fourth only toasts "update is still running" and does nothing. There
   is no way to cancel a run either (`doc/SCREEN.md`, "Not done yet").
3. **The list is long.** 34 rows, most of them in Installed, which says
   little about each beyond `● 0.6ms`. `/` filters by name only, and the
   things a user looks for are usually a state (what failed, what has
   updates, what is off) or a kind of plugin.
4. **Clunky in general.** About twenty keys across two views (the installed
   list and Browse), several of them capitals that mean "the same, for all".
   Selecting several rows (`space`) and then acting is the only way to act on
   more than one row short of "all".

## What ranma is, briefly

A tiling window manager inside a terminal. Everything is **terminal cells**:
characters with a foreground, a background and bold, dim, italic, underline
or reverse. No pixels, no images, no animation beyond a meter filling. A
plugin's screen floats on the right of the workspace, about 60 cells wide on
a normal monitor, and is made of blocks ranma draws (headings, rows with a
mark, a name, a value and keys, a detail area under the list, text, facts,
progress meters, a log, an ask); the plugin never places a cell.

**ranma can change.** Both repositories are the owner's. The first handoff
needed five things a plugin could not yet draw, and they went into ranma for
every plugin. If the right design needs something the blocks cannot do (a
row that stays put while ranma reloads underneath, a second column, a
collapsible section, a footer that is not the keys), draw it and say what it
needs. Likewise the reload: if the right answer is that ranma loads a new or
updated plugin without reloading everything, say so; that is engineering
for later, not a reason to design around it.

## What to design

The installed view, reworked, and how Browse fits beside it:

- **A screen that stays put.** Whatever hako and ranma do underneath, the
  user's selection, scroll position and filter survive it, and nothing
  closes. If the screen must change because a reload happened, decide what
  the user sees: nothing, a quiet note, a row that says "reloading".
- **Working while work runs.** Pressing `u`, `i`, `x` and so on while a run
  goes should do something useful: queue it, or start it beside the run.
  Show what is queued and what is running, and draw cancelling one (a row's
  task, or the whole run).
- **Rows that do not jump.** Today a row holds its section until the run
  ends, then everything moves at once. Decide when a finished row moves, or
  whether sections should move at all while the screen is open.
- **A long list that is easy to scan.** At least: narrowing by state (failed,
  updates, off, not installed, not in spec), by name, and whatever else you
  think earns its place (a tag, where a plugin came from). Consider whether
  Installed should be collapsed or summarised when nothing in it needs you,
  and what a row says at a glance (version? last updated? load time only
  when slow?).
- **Fewer, clearer keys.** Propose the key map. Acting on several rows
  should be easy without a separate selection mode if you can find a way;
  keep the rule that nothing is deleted on one key (`x` asks, `y` answers).
- **Browse beside it.** Browse (plugins from lists, not installed yet) is a
  second view today (`B`). Keep it, merge it, or make it a section; the
  long-list answer above should work there too.

## States to draw

Draw each at 60 cells wide, and the first two also at 44 (a laptop, or a
small window):

- 34 plugins at rest, nothing needing attention
- the same with 2 updates and 1 failed load
- an update of 3 plugins running, while the user installs a fourth and
  scrolls elsewhere in the list
- a run that is being cancelled, and one row that failed mid-run
- the moment ranma reloads after a run: what the user sees, if anything
- a filter by state, and a filter that matches nothing
- the delete ask, in the new layout
- Browse, in whatever form you give it

## Words

Plain English in the UI. `hako` and `ranma` are names; any word the user has
to read to know what something does is English (`update`, `queued`,
`cancel`), never a Japanese word.

## Questions for you

- Queue the second action, or run it beside the first? And what the queue
  looks like on screen.
- What, if anything, the user sees when ranma reloads under the screen.
- How the long list is narrowed: state filters on keys, a filter line that
  takes words like `failed` and `#tag`, collapsible sections, or something
  else.
- The key map, whole.
- Whether Browse stays a separate view.

## Not part of this

- What hako installs or how specs are written: the specs, the lockfile and
  plugin lists stay as they are.
- The bar module and the update toast, unless the new screen changes what
  they should say.
- ranma's settings panel (`o` on a row opens it); only the key that gets
  there is this screen's.

## Before you finish

Before you finish, render every page and board you drew, at each width and
theme the brief asks for, and look at the result. Fix anything cut off,
overlapping, empty or unreadable, then render it again. Don't call a board done
from its markup alone.

When the design is done, append ` [finished]` to the artifact's title, and
end the page with a line that says exactly `Status: finished`.
