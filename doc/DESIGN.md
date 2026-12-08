# hako: decisions

## What it is for

Installing and keeping ranma plugins, the way lazy.nvim does for Neovim:
specs in Lua, a lockfile, one place that shows every plugin's state and does
every operation. ranma's DESIGN.md decided that "a plugin manager, if one is
ever wanted, is itself a plugin"; this is that plugin.

## No lazy-loading (and so not called lazy)

lazy.nvim is named after deferring a plugin's code until its key, command or
event is first used. ranma cannot do that and would gain nothing from it:
binds, options and hooks are only made while the configuration loads (`ranma.bind`
from a timer is an error), so "load this when its key is pressed" would be a
whole reload, which costs what loading it up front does. And ranma plugins
load in about a millisecond. The fields that only mean lazy-loading (`lazy`,
`event`, `cmd`, `ft`, `module`) are refused by name, so a spec copied from a
lazy.nvim config says what is wrong instead of silently doing something else.
`keys` is kept, as plain binds made with the spec.

## Loading goes through ranma.packadd

Plugins are cloned outside the config directory (`$XDG_DATA_HOME/ranma/hako`),
where ranma does not load them by itself, and `setup()` loads each with
`ranma.packadd` in the spec's order. That is what makes `enabled`, `cond`,
`dependencies`, `priority`, `init`, `config` and `opts` mean something; a clone
under `pack/*/start/` would load whether wanted or not, before `init.lua`.

`packadd` (ranma core, 2026-10-10) sources a package's files the way ranma
sources its own: each dropped whole if it fails, with its own load budget,
listed in `ranma health`, watched for a reload. hako never `dofile`s a plugin:
one broken plugin would then fail `init.lua`, which is fatal.

## Nothing hako does can fail init.lua

`setup` runs under `pcall`. A spec it cannot read is dropped with a toast
naming the file and the field; a plugin that fails to load, or whose `opts`
ranma refuses, is listed with the error. ranma starts either way.

## Work in the background, as coroutines

Everything that runs git runs after loading, through `ranma.spawn`. A task is a
coroutine; `task.run(argv)` yields until the process exits, so an operation
reads as straight-line Lua (`clone`, then `checkout`, then `build`, then lock)
while each resume is a callback well inside ranma's 200 ms. Several plugins run
at once (`hako.concurrency`), one operation at a time. What changed what loads
ends in one `reload_config`.

The list reads commits from `.git` files rather than running git: it is drawn
inside a callback, which must not wait on a process.

## Installing is the user's choice

hako clones itself on a first start, and nothing else: a declared plugin that
is not installed waits under *Not installed* until someone picks it (`i`,
`I`, `S`, `hako install`), and a toast says how many there are, once for each
new set. Dotfiles shared between machines declare everything, and not every
machine wants every plugin installed the moment it starts. `a` and
`hako add` are a choice already, so what they add installs.

What was asked for is kept in the store (`pending`) until it lands, because a
reload stops every job: the next load installs what is still pending.
`hako.install_missing = true` installs everything declared, as lazy.nvim
does.

`install = true` on a spec is the same choice made for one plugin
(2026-10-15), for what ranma's default setup brings along: mobile.ranma, the
phone's view, which is useless if it waits for a key nobody presses on the
desk. It is a spec field rather than ranma cloning it as it clones hako, so
the plugin is an ordinary declared one: `{ "masshirodev/mobile.ranma",
enabled = false }` in a spec file merges over the default and `clean`
deletes it, where a clone hako did not know about would sit under *Not in
spec* and come back on the next start. A try is noted with its time in the
store and not repeated within the hour: the store is on disk, so a flag
would mean once ever, and an offline first start would never retry.

**And it means once** (2026-10-15). Turning the plugin off with a spec file
was the only way out, and editing a config to say "no" to something you
never asked for is a poor answer. So when a plugin with `install = true` has
landed (a whole clone with a HEAD, the same test a finished install passes;
a half-made clone is in a part directory and never counts), the store marks
it `installed_once`, on the install or on any load that finds it there.
From then on hako never installs it by itself: `x` on the screen deletes the
clone and leaves the spec alone, since the spec is ranma's default setup or
a file with several in it, which hako does not rewrite. It is then neither
installed again nor counted in the "declared, not installed" toast, and `i`
brings it back. The mark is per machine, in the store rather than the
lockfile, so dotfiles shared between two machines do not carry one's choice
to the other. The lock is written as each plugin lands rather than when the run ends,
for the same reason.

## A clone is renamed into place when it is whole

A reload SIGTERMs every job the old configuration started, and installing
ends in a reload, so a reload in the middle of a run is ordinary (saving a
spec file is one). A clone is therefore made in `.part-<name>` beside the
others, checked out and built there, and renamed to its name only when all of
that worked. A directory under a plugin's name is always a whole one, a
`.part-` one is never loaded, and the next load deletes leftovers and installs
what is still missing. Found the first time hako was switched on for real: a
reload mid-install left half-cloned directories that the next load took as
installed.

**Every ranma server runs hako**, one per terminal, and they share its store
(the pending installs among it): an install from Browse writes a spec file,
both servers reload, and both clone the plugin. With one `.part-<name>`
between them the second clone met the first's ("already exists", or git's
own `BUG:` over refs), and the plugin, installed by the winner, showed as
`✗ clone` (2026-10-11). So the part dir is `.part-<name>.<token>`, a token per
Lua state; a clone first looks whether the plugin has landed, and a rename
that finds it there counts as done. The load's cleanup deletes only part dirs
older than ten minutes, since a newer one may be another server's clone in
progress, and a clone failure whose plugin is installed after all is cleared.

**`add` clones at once** as well as leaving the install pending (2026-10-12).
A reload that fails keeps the old configuration, and an `init.lua` whose bar
names a plugin's module before the plugin is installed fails every reload:
the old configuration never hears of the new spec, so nothing installed the
plugin whose module would have made the config load. Cloning at once breaks
that; a reload that does work stops the clone, and the pending install
finishes it.

## State that outlives a reload

Lua starts over on every reload, and every update ends in one. Update counts,
the last check's time and a task's failure live in `ranma.store("hako")`; the
rest is rebuilt from the specs and the disk each time.

A reload can also come in the middle of a run, from ranma itself: it watches
every plugin's directory and reloads when one changes, and a fast-forward
changes it before the run has locked the plugin or run its `build`. So an
update leaves a note (`landing`) before it moves the checkout and clears it
once it has built; the next load locks whatever is still noted where its
checkout now is, and runs the build the reload cut off. Found when hako
updating itself left the lock at the old commit (2026-10-11). Installs have
the same kind of note (`pending`, above).

The same reload stops the rest of the run, too: with several plugins behind,
the first to land reloads ranma, and the ones still waiting in the run (not
fetched yet, or mid-fetch) were simply dropped, with no failure to show for
it. Found as `U` "failing silently" for zen and ports while kizuna, git and
kumiko landed (2026-10-12). So an update or sync run queues what it was asked
for (`queued`), each plugin leaves the queue once its update ends (landed,
same, or failed), and the next load runs an update over what is still queued,
after any pending install. Every load lands at least one more, so it ends.

Since 2026-12-08 hako holds those reloads instead (`ranma.hold_reload`, "One
queue" below), and the run is no longer stopped: one reload comes at its
end. The notes stay, for a ranma that cannot hold its reloads and for a
reload the user asks for in the middle of a run, which still goes at once.

## The lockfile is the user's

It defaults to the config directory, but the point of it is to sit in
dotfiles, so `lockfile` takes any path. Written sorted, one plugin a line, so
a diff of it reads as what changed. Only declared, managed plugins are kept in
it.

## A rewritten upstream is followed, not refused

An update fast-forwards. On 2026-10-31 agents.ranma's history was rewritten
and force-pushed (a name taken out of every commit: the same files on new
commits), and its update failed for good with git's "refusing to merge
unrelated histories". A clone hako made is hako's, moved only by hako, so
when the fast-forward fails because HEAD is no ancestor of upstream any more
and nothing in the files was changed, the update resets it to upstream and
says `✓ rewritten`; the reflog keeps where it was. A clone with edits in its
files is someone's work and is left, the update failing as before. Commits
made in a clone are not looked for: hako's clones are not where plugins are
developed (a `dir` spec is, and hako never moves one). ranma's own update
does the same with its clone, for the same rewrite of ranma's `main`.

## Removing is narrow on purpose

hako writes spec files (`hako add` → `lua/plugins/<name>.lua`) and deletes
them (`hako remove`), but only a file that declares that one plugin and
nothing else. It never rewrites `init.lua` or a file with several specs: it
says where the spec is. Deleting anything asks first.

## The screen

Built from ranma's design handoff (`doc/handoffs/PLUGIN_MANAGER.md`); what it
needed that `ranma.screen` lacked went into ranma for every plugin, not into
hako. `doc/SCREEN.md` is the account, with where it departs from the handoff.

Reworked on 2026-12-08 from a second handoff (`doc/handoffs/HAKO_REWORK*`):
the first screen closed and reopened at every reload, moved rows when a run
ended, refused a key while a run went, and had become hard to read at 34
plugins. The rework is one list that never closes, never jumps and never
refuses a key, and what it needed went into ranma for every plugin again: a
screen kept over a reload, a hold on reloads, headings that fold, a line of
status on the rule.

- **The screen is kept over a reload, not reopened.** `ranma.screen { id =
  "hako", keep = true }`: ranma keeps it drawn while Lua starts over, and
  hako's load takes it back when `ranma.screen_kept("hako")` says it waits.
  The selection, the scroll, the typed filter and the folds are ranma's and
  stay. What is hako's and must stay too (which group each row is in, the
  query those groups were made for, the outcomes on the rows, the last run)
  is in the store while the screen is open, and forgotten when it closes.
  On a ranma without it, hako still leaves a note and reopens.
- **Rows never change group while the screen is open.** Groups are worked
  out when the screen is opened (asked for: by the key, the palette, the
  module) and when the filter changes, which is the user asking for a new
  list anyway. A row shows its job, then its outcome, where it stands.
- **Folds, not views.** Browse was a second view over the list, with its own
  keys; it is now three folded groups at the end of the one list, under the
  same filter. Installed folds by itself while a group above needs you.
- **Filter words, not state keys.** States (`failed`, `updates`, …),
  `#tag` and `from:list` are words in the one filter line, so there is
  nothing new to learn for them and they add up (`/updates #git`).

## Browse and plugin lists

ranma is too new for Neovim's way of finding plugins (blog posts, dotfiles,
awesome-lists): a new user does not know they exist. So hako browses
**plugin lists**, Dalamud's plugin repositories in shape: one JSON file at a
URL, an official one, and any others a user adds. The design came from a
handoff, and since 2026-12-08 the lists' plugins are groups of the screen's
one list (`doc/SCREEN.md`); `doc/LISTS.md` is the format.

- **A file at a URL, fetched with curl**, not a git repository: a list is
  data, often one file in a repository that holds other things, and curl
  fetches a raw file from anywhere (and `file://` for the tests).
- **Strict, like everything ranma reads.** An unknown field refuses the list
  by name; a newer `format` says "update hako" instead of being half read. A
  list that does not read keeps its last good copy in Browse.
- **Adding a list asks, and says why.** A plugin is Lua that runs as you;
  only the official list is reviewed. The ask comes after the list is
  fetched, so it can say what is in it, and only `y` answers.
- **Installing is `add`**: the spec file is the record of what you chose,
  in your config, editable; installing from a list writes nothing else. Removing a list
  leaves its plugins installed.
- **`hako-lists.json` is written only when you change it**, beside the
  lockfile and configurable like it, so it can live in dotfiles.
- **The words are plain English** ("Available", "plugin lists"): `hako` and
  `ranma` are names, but a word you have to read to understand what something
  does should not need a dictionary.

## One queue

Decided 2026-12-08, with the screen's rework. hako ran one operation at a
time ("sync is still running"), and every plugin that landed reloaded
ranma, which closed the screen and stopped the run.

- **Jobs, one per plugin, side by side.** Every operation on a plugin is a
  job. Up to `hako.concurrency` run at once, across any mix of operations;
  a second job on a plugin already busy waits behind it, so two gits never
  share a clone. A key starts its jobs at once, whatever is running. The
  same operation already waiting for a plugin is not queued twice.
- **Cancelling.** `c` and `C` never ask, since nothing is deleted: a waiting
  job is dropped, and a running one's process group gets SIGTERM
  (`ranma.kill`), after which its coroutine is never resumed. What it leaves
  is put right: a clone's part directory goes, an update that had moved the
  checkout is locked where it landed (the `landing` note), and git's index
  lock is removed, since the git that held it is gone. A plugin's `build`
  written as a Lua function cannot be stopped mid-way; it ends, and is
  counted as cancelled.
- **One reload a run.** While the queue has work hako holds ranma's watch
  reloads (`ranma.hold_reload("hako")`): its own writes into plugin folders
  would set off one per plugin. When the queue empties it reloads once if
  anything that loads changed, or else lets go of the hold, and any reload
  it held back (a spec file `add` wrote, an edit of the user's) goes then.
  `add` takes the hold before it writes the spec file, so the clone runs to
  its end and the plugin loads in the reload after.
- **A run** is from the first job queued to the queue emptying, however
  many keys fed it. What it did (`5 done in 0:41`) is in the store, because
  the reload at its end starts the Lua over.

## Acting on several: filter, then the capital

The first screen had a selection (`space` and `v` marked rows, then `i` and
`u` acted on them). The rework drops it: the capital of a key acts on every
row the filter shows, folded or not, so several plugins are acted on by
filtering for them (`/#git`, then `I`), and `space` peeks at the panes again.
A selection was a second way to say "these", invisible once scrolled, and
easy to forget standing.

From Lua and the palette, `install`, `update`, `check`, `restore` and `add`
still take one name, several separated by spaces, or a list. Adding several
where some cannot be added (a spec file already there) adds the rest and
says why the others were not: one bad name never hides the others, nor is
hidden by them.
