# The screen

`lua/hako/screen.lua` is hako's screen. It is built from the design handoff
`doc/handoffs/HAKO_REWORK_MOCK.txt` (the boards and the designer's answers
are in `doc/handoffs/HAKO_REWORK/`, and the brief is
`doc/briefs/done/HAKO_REWORK.md`), which reworked the first screen
(ranma's `doc/handoffs/PLUGIN_MANAGER.md`) and Browse
(`doc/handoffs/PLUGIN_BROWSER_MOCK.txt`) into one list.

The handoff's aim, in its own words: one list that never closes, never jumps
and never refuses a key. The first screen did all three. It closed and
reopened at every reload, and every plugin that landed set one off. It moved
rows between sections when a run ended. And it refused a second operation
while one ran.

ranma draws the screen (`ranma.screen`); hako only describes it. What the
rework needed that a plugin could not do went into ranma for every plugin
(ranma 0.5.0 after d349818): a screen kept over a reload, a hold on reloads,
headings that fold and can be selected, a line of status on the rule above
the keys, and a footer sentence. ranma's tests draw those against this
handoff's mock cell for cell. On an older ranma hako asks `ranma.has` and
does without them (see the end).

Open it with `leader L` (the `key` given to `setup`; `false` binds nothing),
`hako` in the palette, or a click on the `hako` bar module.

## One list, in groups

In order of what needs you; empty groups are left out, and `tab` goes from
heading to heading. Rows are sorted by name inside a group.

| Group | What is in it | Starts |
| --- | --- | --- |
| Failed | a plugin that failed to load (`✗ load`), a task that failed (`✗ clone`, `✗ pull`, `✗ build`, `✗ fetch`), a spec hako refused (`✗ spec`) | open |
| Updates | installed plugins behind their branch or tag (`↑ 3`) | open |
| Not installed | declared, not cloned (`○ missing`) | open |
| Not in spec | clones under hako's root that nothing declares (`◇ 220K`) | open |
| Installed | everything else that is declared | folded while a group above has rows |
| Not managed | packages cloned by hand into `pack/*/start/` | folded |
| Available | a list's plugins nothing declares | folded |
| Needs a newer ranma | a list's plugins that need a newer ranma (`needs 0.6.0`) | folded |
| Lists | each plugin list: its plugin count, `fetch 0:01`, `✗ 3d old`, `✗ no copy`, `– off` | folded |

**A row at a glance.** An installed plugin's value is how long ago its commit
was made (`2d ago`, dim), or `slow 4.1ms` in the accent when it takes 2ms or
more to load, or its tag when it follows one (`v0.3.0`), or `– off`. Marks
after the name: `local`, `pinned`, `off lock`, `new` (added from here),
`unreviewed` (from a list nobody reviews), `deletes` (an ask would delete
it). A commit's time is read once in the background and kept in the store
by its hash.

**Headings fold**, with `enter` on the heading. A folded one is drawn
`▸ Installed`, and its tag says what it hides: `1 off · 1 slow · rest fine`
for Installed, `from 2 lists` for Available, `1 failed` for Lists. ranma
keeps each fold the user chose through every redraw. A filter opens every
fold.

**Rows never change group while the screen is open.** A row shows its job
where it stands, then the job's outcome: `queued`, a meter
(`clone ━━━●───`), a task and a time (`build 0:04`), `cancelling`, then
`✓ +3`, `✓ same`, `✓ cloned`, `✓ deleted`, `– cancelled`, `✗ pull`. The
groups are worked out when the screen is opened and again when the filter
changes. They are kept in the store, so the reload at the end of a run does
not move them either. A plugin installed from Available stays in Available,
saying `✓ cloned`.

The first line says `Nothing needs you. Checked 12m ago; all load in 31ms.`
when nothing does. When hako opened the screen by itself (to show an install
someone asked for), the first line says why instead.

## The corner, the rule and the footer

The status (top right) is the worst thing on the screen. During a run it is
`5 tasks`, which turns `1 failed` the moment something fails. After a run
it is `✓ 5 done`, until a key. Otherwise it is `2 failed` or `3 updates`. An
ask puts its own word there (`remove?`).

The run is on the rule above the keys, wherever the list is scrolled:
`4 running · 1 queued`, with `c/C cancel` on the rule's right. Once something
is being cancelled it reads `cancelling 2 · 1 dropped`, and `1 failed` is
added in red as soon as a job fails. When the run ends and ranma reloads,
the rule says `5 done · reloading ranma`, ranma puts `reloading` in the
corner, and the footer says `Keys wait a moment for the reload.` Then the
new hako takes the same screen back, and the rule says
`5 done in 0:41 · reloaded` until a key.

## The filter

`/` takes words, and every word has to hold:

| Word | Keeps |
| --- | --- |
| `failed` `updates` `missing` `off` `slow` `local` `pinned` `stray` `working` | the rows in that state (`working`: a job queued or running) |
| `#git` | plugins a list tags `git` (declared ones too, when a list names them) |
| `from:official`, `from:yuzu` | plugins a list names: `official` for the official list, else the first word of the list's name |
| anything else | rows whose name, description or author holds it |

`/updates #git` is what has updates and is tagged git. The count says
`2 of 79` while a filter stands. The lists' own rows match their name alone.
Below the rows, the screen lists the state words, the lists' tags and the
lists' `from:` words. When nothing matches, it says so and lists them.
`ctrl+u` clears the line. `esc` clears a filter you typed, and a second
`esc` closes the screen. `lua/hako/filter.lua` does the matching, and
`tests/filter.lua` tests it with plain Lua.

## Keys

Lower case acts on the selected row, or on the group when a heading is
selected. The capital acts on every row the filter shows, folded or not.
That is how several rows are acted on: filter, then the capital.

| Key | Does | On |
| --- | --- | --- |
| `u` / `U` | update it / every row shown: fetch, fast-forward, build, lock | installed plugins; a heading |
| `i` / `I` | install it / every row shown (a list's plugin gets its spec file written first) | not installed, a failed clone, Available; a heading |
| `x` / `X` | remove it / delete every stray shown (both ask) | most rows; `x` on Not in spec's heading deletes its strays (asks) |
| `r` / `R` | back to the lock / every row shown | pinned, off the lock |
| `c` / `C` | cancel its job / the whole run | a row with a job; a heading; `C` anywhere while a run goes |
| `S` | sync: install and update everything (asks first if it would delete) | the screen |
| `f` | check every plugin for updates, and fetch the lists again | the screen |
| `a` | add a plugin: `owner/repo` or a URL; on a list's row or the Lists heading, add a list | the screen |
| `l` | the log of what updates brought, one group per plugin (its updates of the last 7 days together) | most rows |
| `e` | the file at the error's line, in a pane | a failed load, a refused spec |
| `w` | its repository's page in the browser (`xdg-open`, `open` on macOS) | every plugin with a repository |
| `t` | turn a list off · on | a list |
| `enter` | fold or open a group; a plugin's folder in a new pane | a heading; a row |
| `o` | the selected plugin's options in settings | every plugin row |
| `y` | answers an ask | an ask |

ranma keeps `↑↓` `j` `k`, `tab`, `/`, `space` (peek at the panes), `esc`
and `?` (the keys card). A failed build is built again with `u`.

**Jobs run side by side.** Every key starts its jobs at once: up to
`hako.concurrency` (4) run together, across any mix of updates, installs,
restores, checks and deletes, and never two on one plugin (the second
waits, `queued`). `c` drops a waiting job at once. A running one says
`cancelling` while its process is stopped. A cancelled clone's part directory
is thrown away, and an update that had moved its checkout is locked where it
landed. Rows that finished keep their outcome. ranma reloads once, when the
queue empties, if anything that loads changed.

**Nothing is deleted on one key.** `x`, `X`, and an `S` that would clean put
an ask on the screen. The detail area says exactly what goes, the rows that
would go are marked `deletes`, and only `y` answers (`esc` keeps
everything). How a plugin is removed depends on where it is declared:

- In a file of its own (`lua/plugins/x.lua`): that file and the clone go,
  and ranma reloads after, with the screen staying open.
- With `install = true` anywhere else (ranma's default setup declares
  mobile.ranma so): only its clone goes, and it is not installed again by
  itself. `i` puts it back.
- Anywhere else in `init.lua`: hako explains instead, since it never
  rewrites `init.lua`, and `e` opens the file at the line.

A list is added with `a` on a list's row: its URL is fetched and shown, then
a warning that only `y` answers, since nobody reviews a list but the official
one and its plugins run as you. `x` on a list removes it, after an ask; the
official list is turned off with `t`, never removed. `lua/hako/browse.lua`
makes the lists' rows, and `lua/hako/lists.lua` reads and fetches the lists
(`doc/LISTS.md`).

## Where it departs from the handoff

- **`ranma.screen_kept(id)`.** The handoff had the plugin call `ranma.screen`
  again from its load, always. That would open hako after every reload,
  including the ones made while it was closed. hako asks ranma whether its
  screen was kept, and takes it back only then.
- **A reload ranma waits for: two seconds.** The handoff said "a second or
  two". ranma takes the upper end, since a cold load of many plugins can
  take a second.
- **"Until the next key"** means the next key hako hears. The moving keys
  (`j`, `k`, `tab`) are ranma's, and ranma tells a plugin nothing about
  them, so after a run the rule keeps `5 done in 0:41 · reloaded` until a
  key of hako's, or until the screen is opened again.
- **Folded groups' tags** show whether the group is folded or open: ranma
  keeps the fold and does not tell hako which it is. The mock drew Installed
  open without a tag.
- **"… 25 more"** is not drawn. The mock shortened a long Available group
  that way; hako lists every plugin, and the list scrolls.
- **The keys of a whole screen** (`a`, `f`, `S`, and `C` while a run goes)
  come after the row's in the footer, so they show where there is room. The
  mock left `S` out.
- **Asked for again** (the key, the palette, the bar module), the screen is
  opened again: its groups are worked out afresh, and the outcomes of a run
  that has ended are forgotten. A screen hako opened by itself to show an
  install can stay open a long while, and its groups would otherwise be the
  ones from when it opened.
- **Why hako opened the screen** is the body's first line, not a subtitle
  in the filter's place: a screen that now stays open through reloads would
  otherwise stay without a filter.
- From the first screen, still true:
  - **Line numbers** (`init.lua:3`) come from searching the file for the
    spec's text. Lua in ranma has no `debug` library, so a spec cannot say
    where it was written.
  - **`enabled = false`** is lazy.nvim's meaning: as if not declared.
    `cond = false` is installed and updated, only not loaded. Both show
    `– off`, and the detail says which.
  - **Load failures are not toasted by hako**, since ranma toasts every
    plugin that fails to load. hako toasts what is its own: a spec it
    refused.
  - **Meters** come from git's own progress (`Receiving objects: 60%`). A
    fetch with nothing to receive shows the task and a time instead.
  - **The first run does not install by itself.** hako waits for the user
    to pick (`i`, `I`, `S`) and toasts what is missing.
    `hako.install_missing = true` brings the handoff's first run back.

## On an older ranma

hako asks `ranma.has` for each part, and does without it:

- **No `screen.keep`:** a reload closes the screen. hako leaves a note
  before it reloads and opens the screen again after, on the row a key last
  acted on.
- **No `hold_reload`:** ranma reloads as each plugin lands. The jobs that
  reload stops are taken up again by the next load (`pending`, `queued` and
  `landing` in the store; `doc/DESIGN.md`).
- **No `screen.fold`:** headings are plain titles. They cannot be selected
  or folded, so the lowercase keys act on rows only.
- **No `screen.rule` / `screen.footer`:** the run is said by the corner
  alone, and `esc` closes even with a filter typed.

## Not done yet

- hako's screen has no cell-for-cell test of its own. ranma's tests draw the
  rework's blocks against the mock, and `tests/e2e.sh` checks what hako puts
  on the screen: the groups and states, the filter words, the asks taking
  only `y`, the log and `esc` back, `esc` clearing a filter, the lists'
  groups, installing every row shown, the queue and cancelling, one reload a
  run, and the screen kept over it.
- The handoff's "later, engineering": ranma `packadd`ing a new or updated
  plugin into the running configuration, without a reload. With the screen
  kept over reloads hako no longer depends on it. It would make a run end
  sooner, and keep other plugins' state.
