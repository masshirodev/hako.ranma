#!/bin/bash
# hako end to end: a private, headless ranma server (its own runtime, state
# and config directories, in a tmux server of its own) loading this checkout,
# with plugins cloned from local git repositories. Never touches a real
# session. Needs ranma (with ranma.packadd), tmux and git.
#
#   tests/e2e.sh          run it
#   KEEP=1 tests/e2e.sh   leave the work directory for a look afterwards
#   SHOW=1 tests/e2e.sh   print the screen as it is drawn
#   TMPDIR=dir tests/e2e.sh   put its scratch under dir instead of /tmp
#
# A run cleans up after itself on exit and on HUP, INT and TERM. A runner
# killed outright (SIGKILL) cannot, so every run starts by sweeping what dead
# runs left: see sweep() below.
set -euo pipefail

HAKO=$(cd "$(dirname "$0")/.." && pwd)

# Every run's scratch is named after the shell that runs it, and says who that
# is in an `owner` file, so the next run can tell a dead run's leftovers from a
# live one's. Cleaning up on exit is not enough: a runner that is SIGKILLed (an
# agent's tool timing out) runs no trap, and its ranma server, tmux server and
# directories stayed behind for days (2026-10-26). /tmp is a tmpfs on the
# workstation, so what is left there is RAM. TMPDIR moves all of it.
BASE=${TMPDIR:-/tmp}
BASE=${BASE%/}
TMUX_DIR=${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)

# A process's start time in clock ticks since boot: with its pid it names one
# process, so a pid the kernel has since given to something else does not pass
# for the run that had it. Empty where there is no /proc.
started() {
  local s f
  s=$(cat "/proc/$1/stat" 2>/dev/null) || return 0
  read -r -a f <<< "${s##*) }"
  echo "${f[19]}"
}
# Is the process pid (started at start, when known) still running?
alive() {
  if [ -d /proc/self ]; then
    [ -e "/proc/$1/stat" ] || return 1
    [ -z "$2" ] || [ "$(started "$1")" = "$2" ]
  else
    kill -0 "$1" 2>/dev/null
  fi
}
# Stop everything a run started: its tmux server, then every process of ours
# whose XDG_RUNTIME_DIR is its runtime directory (the ranma server and
# whatever it spawned). Matching on that directory, which no other run or
# session has, is what keeps this off the user's own ranma.
reap() { # runtime dir, tmux socket name
  local pids=() p
  if [ -n "$2" ]; then
    tmux -L "$2" kill-server 2>/dev/null || true
    rm -f "$TMUX_DIR/$2"
  fi
  [ -d /proc/self ] || return 0
  for p in $(grep -lzxF "XDG_RUNTIME_DIR=$1" /proc/[0-9]*/environ 2>/dev/null); do
    p=${p#/proc/} p=${p%/environ}
    [ "$p" = "$$" ] || [ "$p" = "$BASHPID" ] || pids+=("$p")
  done
  [ ${#pids[@]} -gt 0 ] || return 0
  kill "${pids[@]}" 2>/dev/null || true
  # A moment to go on TERM, then KILL whatever has not. A zombie counts as
  # gone: it only waits for its parent.
  local left
  for _ in $(seq 1 20); do
    left=
    for p in "${pids[@]}"; do
      grep -qs '^State:[[:space:]]*[^Z]' "/proc/$p/status" && left=1
    done
    [ -n "$left" ] || return 0
    sleep 0.1
  done
  kill -9 "${pids[@]}" 2>/dev/null || true
}
# One key of a run's owner file.
owner() { sed -n "s/^$2=//p" "$1/owner" 2>/dev/null; }
# Remove the leftovers of runs whose runner is gone: a work directory
# (hako-e2e.<pid>.*) or a runtime directory kept apart for a short socket path
# (hako-rt.<pid>.*). A run whose runner is alive is never touched, nor a work
# directory KEEP=1 kept. Runs from before owners were recorded named their
# directories without a pid and cannot be told apart from a live one: those
# are only listed. Their tmux servers (hako-e2e-<pid>) did carry the pid.
sweep() {
  local d b rest pid start rt sock bases=("$BASE")
  [ "$BASE" = /tmp ] || bases+=(/tmp)
  for d in $(for b in "${bases[@]}"; do printf '%s\n' "$b"/hako-e2e.* "$b"/hako-rt.*; done | sort -u); do
    [ -d "$d" ] || continue
    b=${d##*/}
    case $b in hako-e2e.*) rest=${b#hako-e2e.} ;; *) rest=${b#hako-rt.} ;; esac
    if ! [[ $rest =~ ^[0-9]+\.[^.]+$ ]]; then
      echo "sweep: $d is from before runs recorded an owner; remove it by hand once no older run is going" >&2
      continue
    fi
    pid=${rest%%.*}
    [ -e "$d/kept" ] && continue
    start=$(owner "$d" start)
    alive "$pid" "$start" && continue
    rt=$(owner "$d" rt) sock=$(owner "$d" tmux)
    if [ -z "$rt" ]; then case $b in hako-rt.*) rt=$d ;; *) rt=$d/rt ;; esac; fi
    [ -n "$sock" ] || case $b in hako-e2e.*) sock=$b ;; esac
    reap "$rt" "$sock"
    [ "$rt" = "$d" ] || [ "$rt" = "$d/rt" ] || rm -rf "$rt"
    rm -rf "$d"
    echo "sweep: removed $d, left by runner $pid" >&2
  done
  for d in "$TMUX_DIR"/hako-e2e-*; do
    [ -S "$d" ] || continue
    pid=${d##*/hako-e2e-}
    [[ $pid =~ ^[0-9]+$ ]] || continue
    alive "$pid" "" && continue
    tmux -L "${d##*/}" kill-server 2>/dev/null || true
    rm -f "$d"
    echo "sweep: stopped tmux server ${d##*/}, left by runner $pid" >&2
  done
  return 0
}
sweep

START=$(started $$)
WORK=$(mktemp -d "$BASE/hako-e2e.$$.XXXXXX")
# The socket path ($RT/ranma/1.sock) must stay short (SUN_LEN, 108 bytes with
# its NUL): inside the work directory when that is short enough, else a small
# directory of its own in /tmp, also named for this runner.
if [ ${#WORK} -le 80 ]; then
  RT=$WORK/rt
  mkdir -m 700 "$RT"
else
  RT=$(mktemp -d "/tmp/hako-rt.$$.XXXXXX")
fi
SOCK=${WORK##*/}
printf 'pid=%s\nstart=%s\nrt=%s\ntmux=%s\n' $$ "$START" "$RT" "$SOCK" > "$WORK/owner"
[ "$RT" = "$WORK/rt" ] || cp "$WORK/owner" "$RT/owner"
SRC=$WORK/src CFG=$WORK/cfg ROOT=$WORK/root STATE=$WORK/state
# The lists' files, in a directory deep enough that their URLs share their
# first 120 characters whatever TMPDIR is: hako kept a list's copy under its
# URL cut at 120, and two such lists shared one, the added list then reading
# as the official one (card c482). A long TMPDIR used to be the only way in.
LISTS=$WORK/lists/a-directory-deep-enough-that-two-lists-in-it-share-the-first-hundred-and-twenty-characters-of-their-urls
mkdir -p "$LISTS"
T() { tmux -L "$SOCK" "$@"; }
ENVV=(env -u SSH_CONNECTION -u SSH_TTY -u SSH_CLIENT -u RANMA -u RANMA_SOCKET -u RANMA_PANE -u TMUX
  "XDG_RUNTIME_DIR=$RT" "XDG_CACHE_HOME=$WORK/cache" "XDG_STATE_HOME=$STATE"
  "XDG_DATA_HOME=$WORK/data"
  "RANMA_CONFIG_DIR=$CFG" RANMA_NO_UPDATE_CHECK=1 SHELL=/bin/bash
  "HAKO_OFFICIAL_LIST=file://$LISTS/official.json" "HAKO_OPEN=$WORK/open.sh"
  GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t
  GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t)

cleanup() {
  # Once cleaning up, a second signal must not cut it short.
  trap '' HUP INT TERM
  set +e
  reap "$RT" "$SOCK"
  [ "$RT" = "$WORK/rt" ] || rm -rf "$RT"
  if [ -z "${KEEP:-}" ]; then
    rm -rf "$WORK"
  else
    rm -rf "$RT"
    touch "$WORK/kept"
    echo "kept $WORK (the next run leaves it alone; remove it when done)"
  fi
}
trap cleanup EXIT
# Without these an interrupted run dies without its EXIT trap.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

fail() { echo "FAIL: $*"; echo "--- screen:"; T capture-pane -p -t s 2>/dev/null || true; exit 1; }
ok() { echo "ok   $*"; }
# Lua in the test's server, printed as `ranma lua` prints it. It names the
# test's socket: a pane exports RANMA_SOCKET, and the real server is the one
# it would otherwise reach.
RL() { "${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma lua "$1" 2>&1; }
# Wait until a Lua expression returns true.
until_lua() { # expr, what
  for _ in $(seq 1 80); do [ "$(RL "$1")" = "true" ] && return 0; sleep 0.25; done
  fail "$2: got $(RL "$1")"
}

# A plugin repository: name, then file=content pairs.
repo() {
  local dir=$SRC/$1; shift
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  while [ $# -gt 0 ]; do
    mkdir -p "$(dirname "$dir/${1%%=*}")"
    printf '%s\n' "${1#*=}" > "$dir/${1%%=*}"
    shift
  done
  "${ENVV[@]}" git -C "$dir" add -A
  "${ENVV[@]}" git -C "$dir" commit -q -m init
}

repo alpha.ranma 'plugin/alpha.lua=ranma.option("alpha.n", { type = "int", default = 1 })'
repo dep.ranma 'plugin/dep.lua=DEP_LOADED = true'
repo beta.ranma 'lua/beta.lua=return { ok = true }' \
  'plugin/beta.lua=assert(DEP_LOADED, "dep loads first") ranma.option("beta.ok", { type = "bool", default = (require("beta")).ok })'
repo broken.ranma 'plugin/broken.lua=error("boom")'
repo off.ranma 'plugin/off.lua=error("disabled: never loaded")'
repo slow.ranma 'plugin/slow.lua=ranma.option("slow.n", { type = "int", default = 9 })'
repo plain.ranma 'plugin/plain.lua=ranma.option("plain.n", { type = "int", default = 7 })'
repo gamma.ranma 'plugin/gamma.lua=ranma.option("gamma.n", { type = "int", default = 3 })'

mkdir -p "$CFG/lua/plugins" "$ROOT"
# ranma puts the hako in its data directory on require's path before init.lua
# runs, so that one is this checkout: otherwise require("hako") finds the
# copy ranma cloned from GitHub, and the test tests that.
mkdir -p "$WORK/data/ranma/hako"
ln -s "$HAKO" "$WORK/data/ranma/hako/hako.ranma"
cat > "$CFG/init.lua" <<EOF
-- Every load leaves a mark: the queue reloads once for a run, however many
-- plugins land in it.
do local f = io.open("$WORK/loads", "a") f:write("x") f:close() end
assert(ranma.packadd("$HAKO"))
require("hako").setup({
  "file://$SRC/plain.ranma",
  { "file://$SRC/slow.ranma", build = "sleep 3" },
  { "file://$SRC/alpha.ranma", opts = { n = 5 } },
  { "file://$SRC/beta.ranma", dependencies = { "file://$SRC/dep.ranma" } },
  { "file://$SRC/off.ranma", enabled = false },
  { import = "plugins" },
}, { root = "$ROOT", lockfile = "$CFG/hako-lock.json" })
ranma.bar { right = { "hako", "clock" } }
EOF
echo "return { \"file://$SRC/broken.ranma\" }" > "$CFG/lua/plugins/broken.lua"
echo "return { \"file://$SRC/typo.ranma\", event = \"VeryLazy\" }" > "$CFG/lua/plugins/typo.lua"
echo 'PLAIN_RAN = true' > "$CFG/lua/plugins/plain-config.lua"

T new-session -d -s s -x 120 -y 30 "${ENVV[*]} ranma; sleep 60"
for _ in $(seq 1 40); do RL 'true' >/dev/null 2>&1 && break; sleep 0.25; done

# 1. First start: nothing is cloned until asked; hako says what is missing.
#    Asked, everything declared and enabled is cloned, locked, and loaded on
#    the reload that follows.
sleep 2
[ -z "$(ls -A "$ROOT")" ] || fail "a first start installed something nobody asked for: $(ls "$ROOT")"
T capture-pane -p -t s | grep -q "declared, not installed" || fail "no word about the missing plugins"
ok "a first start installs nothing, and says what is missing"
RL 'require("hako").install()' >/dev/null
# A reload in the middle (slow.ranma's build sleeps) stops the run; what was
# asked for is installed by the load after it all the same.
sleep 1.5
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
until_lua 'return ranma.get("slow.n") == 9' "an install a reload stopped resumes"
ok "an install a reload stopped resumes on the next load"
until_lua 'local l = io.open("'"$CFG"'/hako-lock.json") and io.open("'"$CFG"'/hako-lock.json"):read("a") or "" return l:find("alpha") ~= nil and l:find("broken") ~= nil and ranma.get("alpha.n") ~= nil' "installed and reloaded"
ok "missing plugins installed, locked, reloaded"
[ "$(RL 'return ranma.get("alpha.n")')" = "5" ] || fail "opts applied: alpha.n is $(RL 'return ranma.get("alpha.n")')"
ok "opts went to ranma.set { alpha = ... }"
[ "$(RL 'return ranma.get("plain.n")')" = "7" ] || fail "a bare string beside tables in setup's list was not read as a spec"
ok "setup's list: a bare string beside tables is a spec of its own"
[ "$(RL 'return ranma.get("beta.ok")')" = "true" ] || fail "beta (after dep, with its lua/) did not load"
ok "a dependency loads first; a package's lua/ is on require's path"
[ ! -e "$ROOT/off.ranma" ] || fail "a disabled plugin was installed"
ok "enabled = false installs nothing"
[ "$(RL 'return require("hako.state").by_name["broken.ranma"].loaded')" = "false" ] || fail "broken counted as loaded"
RL 'return require("hako.state").by_name["broken.ranma"].errors[1]' | grep -q boom || fail "broken's error not kept"
ok "a failing plugin is reported, and ranma runs on"
spec_errors() { RL 'local o = {} for _, e in ipairs(require("hako.state").spec_errors) do o[#o+1] = e.spec .. ": " .. e.error end return table.concat(o, "\n")'; }
spec_errors | grep -q 'does not lazy-load' || fail "lazy.nvim's event field not refused: $(spec_errors)"
ok "a lazy-loading field is refused by name, the rest load"
spec_errors | grep -q 'plain-config.lua: it returns no spec.*goes in plugin/' || fail "plain Lua among the specs not pointed at plugin/"
ok "a spec file that returns nothing is told where plain Lua goes"
# Gone before the screen is looked at, whose rows the later steps count.
rm "$CFG/lua/plugins/plain-config.lua"
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
sleep 1

# 2. Check and update.
until_lua 'return require("hako.ops").running() == nil' "install run finished"
old=$(git -C "$ROOT/alpha.ranma" rev-parse HEAD)
printf '%s\n' 'ranma.option("alpha.n", { type = "int", default = 1 })' 'ranma.option("alpha.v", { type = "string", default = "two" })' > "$SRC/alpha.ranma/plugin/alpha.lua"
"${ENVV[@]}" git -C "$SRC/alpha.ranma" commit -qam two
RL 'require("hako").check()' >/dev/null
until_lua 'local u = require("hako.ops").updates()["alpha.ranma"] return u ~= nil and u.n == 1' "check counts one new commit"
ok "check: alpha is 1 behind"
RL 'require("hako").update()' >/dev/null
until_lua 'return ranma.get("alpha.v") == "two"' "update fast-forwards and reloads"
new=$(git -C "$ROOT/alpha.ranma" rev-parse HEAD)
grep -q "$new" "$CFG/hako-lock.json" || fail "the lock did not move to $new"
ok "update: fast-forwarded, locked, reloaded"

# 3. Restore to an older lock.
sed -i "s/$new/$old/" "$CFG/hako-lock.json"
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
sleep 1
RL 'require("hako").restore()' >/dev/null
for _ in $(seq 1 40); do [ "$(git -C "$ROOT/alpha.ranma" rev-parse HEAD)" = "$old" ] && break; sleep 0.25; done
[ "$(git -C "$ROOT/alpha.ranma" rev-parse HEAD)" = "$old" ] || fail "restore did not go back to $old"
ok "restore: back at the lockfile's commit"

# 3b. An update a reload stopped after the checkout moved (ranma reloads as
#     soon as a plugin's files change, which a fast-forward does before the
#     run locks it): the next load locks it where it landed.
git -C "$ROOT/alpha.ranma" merge -q --ff-only "$new"
RL 'local s = require("hako.state").store local a = s:get("landing") or {} a["alpha.ranma"] = { build = false } s:set("landing", a)' >/dev/null
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
for _ in $(seq 1 40); do grep -q "$new" "$CFG/hako-lock.json" && break; sleep 0.25; done
grep -q "$new" "$CFG/hako-lock.json" || fail "an update a reload stopped was not locked where it landed"
ok "an update a reload stopped is locked on the next load"

# 3c. Updating several at once: the first to land changes a plugin's files,
#     ranma reloads, and the run stops with the rest never fetched. The next
#     load takes them up again, until all of them have landed.
for r in alpha plain; do
  printf '%s\n' "-- $r three" >> "$SRC/$r.ranma/plugin/$r.lua"
  "${ENVV[@]}" git -C "$SRC/$r.ranma" commit -qam three
done
# One at a time, and alpha's fetch as slow as a real remote's (a local one
# is done inside ranma's reload debounce), so the reload plain's landing sets
# off always comes with alpha still to go.
git -C "$ROOT/alpha.ranma" config remote.origin.uploadpack "sleep 1; git-upload-pack"
echo 'ranma.set({ hako = { concurrency = 1 } })' >> "$CFG/init.lua"
until_lua 'return ranma.get("hako.concurrency") == 1' "concurrency 1 loaded"
RL 'require("hako").update()' >/dev/null
for _ in $(seq 1 80); do
  [ "$(git -C "$ROOT/alpha.ranma" rev-parse HEAD)" = "$(git -C "$SRC/alpha.ranma" rev-parse HEAD)" ] \
    && [ "$(git -C "$ROOT/plain.ranma" rev-parse HEAD)" = "$(git -C "$SRC/plain.ranma" rev-parse HEAD)" ] && break
  sleep 0.25
done
for r in alpha plain; do
  [ "$(git -C "$ROOT/$r.ranma" rev-parse HEAD)" = "$(git -C "$SRC/$r.ranma" rev-parse HEAD)" ] \
    || fail "$r was left behind by an update a reload stopped"
done
until_lua 'return next(require("hako.state").store:get("queued") or {}) == nil and require("hako.ops").running() == nil' "the update queue empties"
for r in alpha plain; do
  grep -q "$(git -C "$SRC/$r.ranma" rev-parse HEAD)" "$CFG/hako-lock.json" || fail "$r not locked where it landed"
done
git -C "$ROOT/alpha.ranma" config --unset remote.origin.uploadpack
sed -i '/concurrency = 1/d' "$CFG/init.lua"
until_lua 'return ranma.get("hako.concurrency") == 4' "concurrency back to 4"
ok "an update a reload stopped goes on with the rest on the next load"

# 3d. Upstream's history rewritten and force-pushed (agents.ranma, 2026-10-31:
#     a name taken out of every commit): the same files on commits the clone
#     never had, which no fast-forward reaches. The clone goes to upstream;
#     with an edit in its files it is left, and the update fails.
rewrite() {
  "${ENVV[@]}" git -C "$SRC/alpha.ranma" checkout -q --orphan rewritten
  "${ENVV[@]}" git -C "$SRC/alpha.ranma" commit -qm "$1"
  "${ENVV[@]}" git -C "$SRC/alpha.ranma" branch -q -M rewritten main
}
rewrite "alpha, rewritten"
RL 'require("hako").update("alpha.ranma")' >/dev/null
for _ in $(seq 1 40); do
  [ "$(git -C "$ROOT/alpha.ranma" rev-parse HEAD)" = "$(git -C "$SRC/alpha.ranma" rev-parse HEAD)" ] && break
  sleep 0.25
done
[ "$(git -C "$ROOT/alpha.ranma" rev-parse HEAD)" = "$(git -C "$SRC/alpha.ranma" rev-parse HEAD)" ] \
  || fail "an update did not follow a rewritten upstream"
until_lua 'return require("hako.ops").running() == nil' "the rewrite's update finished"
grep -q "$(git -C "$SRC/alpha.ranma" rev-parse HEAD)" "$CFG/hako-lock.json" || fail "a rewritten plugin was not locked"
ok "update: follows a rewritten upstream"
kept=$(git -C "$ROOT/alpha.ranma" rev-parse HEAD)
rewrite "alpha, rewritten again"
echo "-- an edit of the user's" >> "$ROOT/alpha.ranma/plugin/alpha.lua"
RL 'require("hako").update("alpha.ranma")' >/dev/null
sleep 1
until_lua 'return require("hako.ops").running() == nil' "the edited clone's update finished"
[ "$(git -C "$ROOT/alpha.ranma" rev-parse HEAD)" = "$kept" ] || fail "an update reset a clone with edits in it"
grep -q "an edit of the user's" "$ROOT/alpha.ranma/plugin/alpha.lua" || fail "an update threw away an edit"
git -C "$ROOT/alpha.ranma" checkout -q -- plugin/alpha.lua
RL 'require("hako").update("alpha.ranma")' >/dev/null
for _ in $(seq 1 40); do
  [ "$(git -C "$ROOT/alpha.ranma" rev-parse HEAD)" = "$(git -C "$SRC/alpha.ranma" rev-parse HEAD)" ] && break
  sleep 0.25
done
until_lua 'return require("hako.ops").running() == nil' "the clean clone's update finished"
ok "update: a rewritten upstream leaves a clone with edits alone"

# 4. Clean.
mkdir -p "$ROOT/stray.ranma"
RL 'require("hako.ops").clean(true)' >/dev/null
for _ in $(seq 1 40); do [ ! -e "$ROOT/stray.ranma" ] && break; sleep 0.25; done
[ ! -e "$ROOT/stray.ranma" ] || fail "clean left stray.ranma"
[ -d "$ROOT/alpha.ranma" ] || fail "clean deleted a declared plugin"
ok "clean: deletes what nothing declares, only that"

# 4b. A clone a reload stopped half made is never loaded, and the next load
#     clears it away.
mkdir -p "$ROOT/.part-half.ranma/plugin"
echo 'error("a half-made clone was loaded")' > "$ROOT/.part-half.ranma/plugin/half.lua"
touch -d '-20 min' "$ROOT/.part-half.ranma"
# A fresh one may be another server's clone, still going: it stays.
mkdir -p "$ROOT/.part-busy.ranma.othr"
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
for _ in $(seq 1 40); do [ ! -e "$ROOT/.part-half.ranma" ] && break; sleep 0.25; done
[ ! -e "$ROOT/.part-half.ranma" ] || fail "a leftover part dir was not cleared"
[ -d "$ROOT/.part-busy.ranma.othr" ] || fail "a fresh part dir (another server's clone) was deleted"
rm -rf "$ROOT/.part-busy.ranma.othr"
RL 'for _, p in ipairs(require("hako").plugins()) do if p.name:find("half") then return "loaded" end end return "no"' | grep -q no || fail "a part dir was taken for a plugin"
ok "a half-made clone is never a plugin, and is cleared on load"

# 5. Add: a file of its own, then the reload installs it.
RL 'require("hako.ops").add("file://'"$SRC"'/gamma.ranma")' >/dev/null
[ -f "$CFG/lua/plugins/gamma.lua" ] || fail "add wrote no spec file"
until_lua 'return ranma.get("gamma.n") == 3' "an added plugin installs and loads"
ok "add: lua/plugins/gamma.lua written, installed, loaded"

# 5b. Install multiple plugins at once by name.
repo kappa.ranma 'plugin/kappa.lua=ranma.option("kappa.n", { type = "int", default = 11 })'
repo lambda.ranma 'plugin/lambda.lua=ranma.option("lambda.n", { type = "int", default = 12 })'
echo 'return { "file://'"$SRC"'/kappa.ranma" }' > "$CFG/lua/plugins/kappa.lua"
echo 'return { "file://'"$SRC"'/lambda.ranma" }' > "$CFG/lua/plugins/lambda.lua"
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
until_lua 'return require("hako.state").by_name["kappa.ranma"] ~= nil and require("hako.state").by_name["lambda.ranma"] ~= nil' "new plugins declared"
RL 'require("hako").install("kappa.ranma lambda.ranma")' >/dev/null
until_lua 'return ranma.get("kappa.n") == 11 and ranma.get("lambda.n") == 12' "install multiple names installs and loads both"
ok "install: multiple plugins by name install and reload together"
rm -f "$CFG/lua/plugins/kappa.lua" "$CFG/lua/plugins/lambda.lua"
rm -rf "$ROOT/kappa.ranma" "$ROOT/lambda.ranma"
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
until_lua 'return require("hako.state").by_name["kappa.ranma"] == nil and require("hako.state").by_name["lambda.ranma"] == nil' "cleaned up test plugins"

# 5c. Adding several where one cannot be: the others are added, and the one
#     that was not still says why (its spec file is there already).
repo mu.ranma 'plugin/mu.lua=ranma.option("mu.n", { type = "int", default = 13 })'
echo '-- the user'"'"'s own' > "$CFG/lua/plugins/nu.lua"
out=$(RL 'local n, e = require("hako.ops").add({ "file://'"$SRC"'/mu.ranma", "file://'"$SRC"'/nu.ranma" }) return table.concat(n or {}, ",") .. " | " .. tostring(e)')
case "$out" in *'mu.ranma | '*'nu.lua exists'*) ;; *) fail "add of several: $out" ;; esac
until_lua 'return ranma.get("mu.n") == 13' "the one that could be added is installed"
grep -q "the user's own" "$CFG/lua/plugins/nu.lua" || fail "add of several overwrote a spec file"
ok "add: several at once, one refused and said, the rest installed"
rm -f "$CFG/lua/plugins/mu.lua" "$CFG/lua/plugins/nu.lua"
rm -rf "$ROOT/mu.ranma"
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
until_lua 'return require("hako.state").by_name["mu.ranma"] == nil' "cleaned up mu"

# 6. The screen.
scr() { T capture-pane -p -t s; }
wait_screen() { # pattern, what
  for _ in $(seq 1 40); do scr | grep -q -- "$1" && return 0; sleep 0.25; done
  fail "$2 (no \"$1\" on screen)"
}
mkdir -p "$ROOT/stray.ranma"
RL 'require("hako").open()' >/dev/null
wait_screen "hako" "the screen opens"
wait_screen "Failed" "the Failed section"
wait_screen "✗ load" "a plugin that failed to load says so"
wait_screen "✗ spec" "a spec hako refused is listed"
wait_screen "Not in spec" "a stray has its section"
scr | tail -1 | grep -q "✗ 2 failed" || fail "the bar module: $(scr | tail -1)"
ok "the screen: sections, states, and the bar module"
# A state word filters: the failed rows alone.
T send-keys -t s / failed Enter
wait_screen " of " "the filter counts what it shows"
wait_screen "broken.ranma" "a failed plugin is shown by /failed"
scr | grep -q "alpha.ranma" && fail "/failed showed a plugin that did not fail"
T send-keys -t s / BSpace BSpace BSpace BSpace BSpace BSpace BSpace Enter
for _ in $(seq 1 20); do scr | grep -q " of " || break; sleep 0.25; done
scr | grep -q " of " && fail "the filter did not clear"
ok "/failed: a state word keeps the rows in that state"
# SHOW=1 prints the screen as drawn, to hold up against the handoff's mock.
if [ -n "${SHOW:-}" ]; then scr; fi
T send-keys -t s a
wait_screen "+ " "a: the line being typed"
wait_screen " add " "a: the status says add"
T send-keys -t s x / y
wait_screen "+ x/y" "a: typing goes into the line"
T send-keys -t s Escape
for _ in $(seq 1 20); do scr | grep -q "+ x/y" || break; sleep 0.25; done
scr | grep -q "+ x/y" && fail "esc did not take the add ask down"
ok "a: an ask with a typed line, esc cancels"
T send-keys -t s S
wait_screen "sync?" "S with a stray asks first"
wait_screen "deletes" "the stray is marked deletes"
T send-keys -t s u
sleep 0.5
[ -d "$ROOT/stray.ranma" ] || fail "a key other than the answers deleted something"
T send-keys -t s Escape
sleep 0.5
[ -d "$ROOT/stray.ranma" ] || fail "esc deleted the stray"
ok "S: asks before it deletes; nothing but y answers"
# l is a row's key: filter down to alpha (a heading can be selected on a
# ranma with folds, so j moves onto the row; with one row it stays there).
T send-keys -t s / alpha Enter
wait_screen " of " "the name filter"
T send-keys -t s j l
wait_screen "log · the last 7 days" "l pushes the log"
wait_screen "esc back" "the log says esc back"
wait_screen "alpha.ranma" "the log holds the update made above"
T send-keys -t s Escape
wait_screen "alpha.ranma" "esc comes back to the list"
scr | grep -q "log · the last 7 days" && fail "esc did not come back from the log"
ok "l: the log, and esc back to the list"
if [ "$(RL 'return ranma.has("screen.footer")')" = "true" ]; then
  T send-keys -t s Escape
  for _ in $(seq 1 20); do scr | grep -q " of " || break; sleep 0.25; done
  scr | grep -q " of " && fail "esc did not clear the typed filter first"
  [ "$(RL 'return require("hako.screen").is_open()')" = "true" ] || fail "the first esc closed the screen"
  ok "esc: clears a typed filter before it closes"
else
  T send-keys -t s / BSpace BSpace BSpace BSpace BSpace Enter
fi
# w opens a plugin's repository in the browser: the opener here only writes
# down what it was given. A repository on disk has no page, so no w.
printf '#!/bin/sh\necho "$1" > "%s/opened"\n' "$WORK" > "$WORK/open.sh"
chmod +x "$WORK/open.sh"
[ "$(RL 'local u = require("hako.util"); return table.concat({ u.web_url("masshirodev/zen.ranma"), u.web_url("git@github.com:a/b.git"), u.web_url("ssh://git@codeberg.org/c/d.git"), u.web_url("https://gitlab.com/e/f.git") }, " ")')" = \
  '"https://github.com/masshirodev/zen.ranma https://github.com/a/b https://codeberg.org/c/d https://gitlab.com/e/f"' ] ||
  fail "web_url: $(RL 'return require("hako.util").web_url("git@github.com:a/b.git")')"
[ "$(RL 'return require("hako.util").web_url("/tmp/x.ranma") == nil')" = "true" ] || fail "a path has a page"
RL 'require("hako.util").open_url("https://github.com/masshirodev/hako.ranma")' >/dev/null
for _ in $(seq 1 20); do [ -s "$WORK/opened" ] && break; sleep 0.25; done
[ "$(cat "$WORK/opened" 2>/dev/null)" = "https://github.com/masshirodev/hako.ranma" ] || fail "open_url did not run the opener"
ok "w: a repository's page, opened by the desktop's opener"

# 7. What the lists offer, as the last groups of the one list. The official
#    list is a local file here (HAKO_OFFICIAL_LIST), and so is the one added
#    with a.
repo zeta.ranma 'plugin/zeta.lua=ranma.option("zeta.n", { type = "int", default = 4 })'
repo theta.ranma 'plugin/theta.lua=ranma.option("theta.n", { type = "int", default = 6 })'
repo eta.ranma 'plugin/eta.lua=ranma.option("eta.n", { type = "int", default = 8 })'
cat > "$LISTS/official.json" <<JSON
{ "format": 1, "name": "ranma plugins", "plugins": [
  { "repo": "file://$SRC/zeta.ranma", "description": "Zeta: a plugin to install.", "author": "t", "tags": ["git", "bar"] },
  { "repo": "file://$SRC/theta.ranma", "description": "Theta: another to install.", "author": "t", "tags": ["git"] },
  { "repo": "file://$SRC/plain.ranma", "description": "Plain: declared and installed.", "author": "t", "tags": ["bar"] },
  { "repo": "file://$SRC/far.ranma", "description": "Far: needs a ranma from the future.", "author": "t", "ranma": "9.0.0" }
] }
JSON
cat > "$LISTS/third.json" <<JSON
{ "format": 1, "name": "kenji's plugins", "plugins": [
  { "repo": "file://$SRC/eta.ranma", "description": "Eta: from a list nobody reviews.", "author": "kenji" }
] }
JSON
out=$(RL 'require("hako").browse()') || fail "browse: $out"
wait_screen "2 to browse" "the official list lands: two plugins nothing declares"
wait_screen "Available" "what can be installed has its group"
# The last groups, at the list's end (open on a ranma without folds).
T send-keys -t s End
wait_screen "Needs a newer ranma" "a plugin for a newer ranma has its group"
wait_screen "Lists" "the lists are the last group"
T send-keys -t s Home
if [ -n "${SHOW:-}" ]; then scr; fi
ok "the lists' plugins: groups at the end of the one list"
# One filter over both: a #tag keeps what you have and what you could have,
# and the lists go.
T send-keys -t s / '#git' Enter
wait_screen "2 of " "a #tag filters what the lists offer"
wait_screen "zeta.ranma" "zeta is tagged git"
scr | grep -q "kenji\|Lists ─" && fail "the lists stayed while a tag filter stands"
ok "/#git: the tagged plugins, the lists gone"
# I installs every row the filter shows: both, each from its list.
loads_before=$(wc -c < "$WORK/loads")
T send-keys -t s I
until_lua 'return ranma.get("zeta.n") == 4 and ranma.get("theta.n") == 6' "I installs every plugin shown"
if [ "$(RL 'return ranma.has("hold_reload")')" = "true" ]; then
  sleep 2
  n=$(( $(wc -c < "$WORK/loads") - loads_before ))
  [ "$n" = 1 ] || fail "installing two from the lists loaded ranma $n times"
  ok "I: two spec files written and cloned, one reload"
fi
grep -q "from ranma plugins" "$CFG/lua/plugins/zeta.lua" || fail "the spec file does not say which list: $(cat "$CFG/lua/plugins/zeta.lua")"
grep -q "from ranma plugins" "$CFG/lua/plugins/theta.lua" || fail "the spec file does not say which list: $(cat "$CFG/lua/plugins/theta.lua")"
ok "I: every plugin shown installed, its spec written, loaded"
if [ "$(RL 'return ranma.has("screen.keep")')" = "true" ]; then
  # The reload at the end of the queue kept the screen: still open, still
  # filtered, the rows where they were with how their jobs ended.
  until_lua 'return require("hako.screen").is_open()' "the screen is taken back after the reload"
  wait_screen "#git" "the filter outlives the reload"
  wait_screen "✓ cloned" "the outcomes outlive the reload"
  wait_screen "reloaded" "the rule says the run reloaded ranma"
  ok "the screen outlives the reload: its filter, its rows, the run's outcome"
fi
# a on a list's row (or the Lists heading) adds a list. The name filter
# finds them. Keys wait while a kept screen is being taken back.
if [ "$(RL 'return ranma.has("screen.keep")')" = "true" ]; then
  until_lua 'return not ranma.screen_kept("hako")' "the kept screen is taken back"
fi
T send-keys -t s / BSpace BSpace BSpace BSpace BSpace ranma Space plugins Enter
wait_screen "1 of \|0 of " "the list's name filters"
T send-keys -t s a
wait_screen "add list" "a on a list asks for a list's URL"
T send-keys -t s "file://$LISTS/third.json" Enter
wait_screen "add list?" "a fetched list asks before it is added"
wait_screen "Nobody reviews this list" "the warning"
T send-keys -t s u
sleep 0.5
grep -q third "$CFG/hako-lists.json" 2>/dev/null && fail "a key other than y added the list"
T send-keys -t s y
for _ in $(seq 1 20); do grep -q third "$CFG/hako-lists.json" 2>/dev/null && break; sleep 0.25; done
grep -q third "$CFG/hako-lists.json" || fail "hako-lists.json does not have the list"
T send-keys -t s / BSpace BSpace BSpace BSpace BSpace BSpace BSpace BSpace BSpace BSpace BSpace BSpace BSpace BSpace from:kenji Enter
wait_screen " eta\.ranma" "the added list's plugin shows"
wait_screen "unreviewed" "a plugin from it is marked unreviewed"
ok "a: fetched, warned, y adds it to hako-lists.json; from:list finds its plugin"
mv "$LISTS/third.json" "$LISTS/third.gone"
T send-keys -t s f
until_lua 'local n = 0 for _, l in ipairs(require("hako.browse").lists()) do if l.status.error then n = n + 1 end end return n == 1' "f fetches the lists again"
sleep 0.5
scr | grep -q ' eta\.ranma' || fail "the failed list's last copy is not shown"
ok "f: a list that fails keeps its last copy"
RL 'local l = require("hako.lists") for _, x in ipairs(l.read_config()) do if x.url:find("third") then l.remove(x.url) end end require("hako.screen").changed()' >/dev/null
for _ in $(seq 1 20); do scr | grep -q ' eta\.ranma' || break; sleep 0.25; done
scr | grep -q ' eta\.ranma' && fail "a removed list's plugins are still listed"
grep -q third "$CFG/hako-lists.json" && fail "the removed list is still in hako-lists.json"
ok "a removed list's plugins leave the list"
RL 'require("hako.screen")' >/dev/null
T send-keys -t s / BSpace BSpace BSpace BSpace BSpace BSpace BSpace BSpace BSpace BSpace Enter Escape Escape
for _ in $(seq 1 20); do [ "$(RL 'return require("hako.screen").is_open()')" = "false" ] && break; sleep 0.25; done

# 7b. The queue: jobs side by side, one per plugin, cancelled with c or C.
#     alpha's fetch is slowed so its update is still running when cancelled;
#     a check of alpha waits behind it (one job per plugin) and is dropped.
git -C "$ROOT/alpha.ranma" config remote.origin.uploadpack "sleep 5; git-upload-pack"
printf '%s\n' "-- four" >> "$SRC/alpha.ranma/plugin/alpha.lua"
"${ENVV[@]}" git -C "$SRC/alpha.ranma" commit -qam four
RL 'require("hako").update("alpha.ranma") require("hako").check("alpha.ranma")' >/dev/null
until_lua 'local j = require("hako.ops").job("alpha.ranma") return j ~= nil and j.status == "running"' "the update runs"
[ "$(RL 'return require("hako.ops").counts().queued')" = "1" ] || fail "the check did not wait behind the update: $(RL 'return require("hako.ops").counts().queued')"
ok "the queue: a second job on one plugin waits"
RL 'require("hako.ops").cancel_all()' >/dev/null
until_lua 'return require("hako.ops").running() == nil' "C ends the run"
[ "$(RL 'return (require("hako.ops").results()["alpha.ranma"] or {})[1]')" = '"– cancelled"' ] || fail "the cancelled row: $(RL 'return (require("hako.ops").results()["alpha.ranma"] or {})[1]')"
[ "$(RL 'return require("hako.ops").last_run().cancelled')" = "1" ] || fail "the running update was not counted cancelled"
pgrep -f "sleep 5; git-upload-pack" >/dev/null && fail "the cancelled fetch's process is still running"
[ ! -e "$ROOT/alpha.ranma/.git/index.lock" ] || fail "a cancelled job left git's lock behind"
ok "C: the running job stopped, the waiting one dropped"
git -C "$ROOT/alpha.ranma" config --unset remote.origin.uploadpack

# 7c. One reload for a run, however many plugins land in it (a ranma that
#     can hold its reloads).
if [ "$(RL 'return ranma.has("hold_reload")')" = "true" ]; then
  printf '%s\n' "-- five" >> "$SRC/plain.ranma/plugin/plain.lua"
  "${ENVV[@]}" git -C "$SRC/plain.ranma" commit -qam five
  before=$(wc -c < "$WORK/loads")
  RL 'require("hako").update("alpha.ranma plain.ranma")' >/dev/null
  for r in alpha plain; do
    for _ in $(seq 1 60); do
      [ "$(git -C "$ROOT/$r.ranma" rev-parse HEAD)" = "$(git -C "$SRC/$r.ranma" rev-parse HEAD)" ] && break
      sleep 0.25
    done
  done
  until_lua 'return require("hako.ops").running() == nil and require("hako.state").held == false' "the run ends"
  sleep 2
  after=$(wc -c < "$WORK/loads")
  [ $((after - before)) = 1 ] || fail "a run of two updates loaded ranma $((after - before)) times"
  ok "hold_reload: two updates land, ranma reloads once"
fi

# 8. A bar that names a plugin's module before the plugin is installed: every
#    reload fails and keeps the old configuration, which has never heard of
#    the plugin. Adding it clones it at once, so the next reload has the
#    module and loads.
repo modded.ranma 'plugin/modded.lua=ranma.module("modded", { render = function() return "modded" end })'
cp "$CFG/init.lua" "$WORK/init.before"
sed -i 's/ranma.bar { right = { "hako", "clock" } }/ranma.bar { right = { "hako", "modded", "clock" } }/' "$CFG/init.lua"
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
sleep 1
[ "$(RL 'return require("hako.state").by_name["modded.ranma"] == nil')" = "true" ] || fail "the failing config was taken"
RL 'require("hako.ops").add("file://'"$SRC"'/modded.ranma")' >/dev/null
until_lua 'return require("hako.state").by_name["modded.ranma"] ~= nil and require("hako.state").by_name["modded.ranma"].loaded == true' "a plugin whose module the bar already names installs, and the config loads"
ok "add clones at once: a bar naming the plugin's module no longer locks it out"
cp "$WORK/init.before" "$CFG/init.lua"

# 9. install = true: installed without asking, once, as ranma's default setup
#    declares mobile.ranma. A spec file that disables it wins the merge, and
#    nothing is cloned. Once it has landed, removing it sticks; a plugin that
#    never landed is tried again, but at most once an hour.
repo auto.ranma 'plugin/auto.lua=ranma.option("auto.n", { type = "int", default = 4 })'
repo autooff.ranma 'plugin/autooff.lua=error("disabled: never loaded")'
echo "return { { \"file://$SRC/auto.ranma\", install = true }, { \"file://$SRC/autooff.ranma\", install = true }, { \"file://$SRC/later.ranma\", install = true } }" > "$CFG/lua/plugins/auto.lua"
echo "return { \"file://$SRC/autooff.ranma\", enabled = false }" > "$CFG/lua/plugins/zz-autooff.lua"
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
until_lua 'return ranma.get("auto.n") == 4' "install = true installs without asking"
ok "install = true: installed and loaded without asking"
[ ! -e "$ROOT/autooff.ranma" ] || fail "enabled = false in a later spec file did not win over install = true"
ok "enabled = false merged over install = true installs nothing"
until_lua 'return (ranma.store("hako"):get("installed_once") or {})["auto.ranma"] == true' "the once mark after it landed"
[ "$(RL 'return (ranma.store("hako"):get("installed_once") or {})["later.ranma"] == nil')" = "true" ] || fail "a clone that failed was marked installed"
ok "landed: marked installed once; a failed clone is not"
# x on the screen, for a plugin no spec file of its own declares: the clone
# goes, the specs stay, and it is not installed again or counted as missing.
[ "$(RL 'return require("hako.ops").remove_clone("auto.ranma")')" = "true" ] || fail "remove_clone refused"
for _ in $(seq 1 40); do [ ! -e "$ROOT/auto.ranma" ] && break; sleep 0.25; done
sleep 2
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
sleep 3
[ ! -e "$ROOT/auto.ranma" ] || fail "a plugin installed once and removed came back"
grep -q "auto.ranma" "$CFG/lua/plugins/auto.lua" || fail "removing the clone touched the spec"
[ "$(RL 'return ranma.store("hako"):get("told_missing") or ""')" != "" ] && \
  RL 'return ranma.store("hako"):get("told_missing")' | grep -q auto && fail "a removed plugin was counted as missing"
ok "x: the clone goes, the spec stays, and it is not installed again"
RL 'require("hako").install("auto.ranma")' >/dev/null
until_lua 'return ranma.get("auto.n") == 4' "i puts a removed plugin back"
ok "i puts it back"
# later.ranma's clone failed (no repository yet). Made now, it is not
# cloned again within the hour.
repo later.ranma 'plugin/later.lua=ranma.option("later.n", { type = "int", default = 1 })'
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
sleep 3
[ ! -e "$ROOT/later.ranma" ] || fail "a plugin tried within the hour was cloned again"
ok "a clone that failed is tried again at most once an hour"
rm "$CFG/lua/plugins/auto.lua" "$CFG/lua/plugins/zz-autooff.lua"

# The sweep at the start of every run: a runner that is gone leaves its
# directories and processes to the next run; a live runner's are never
# touched, nor a pid the kernel gave to someone else mistaken for it, nor a
# directory KEEP=1 kept. Stand-ins: a sleep for a live runner, a subshell
# that has exited for a dead one.
if [ -d /proc/self ]; then
  sleep 300 & live=$!
  ( exit 0 ) & dead=$!
  wait "$dead" || true
  fake() { # pid, start: a work directory as that runner would leave it
    local d
    d=$(mktemp -d "$BASE/hako-e2e.$1.XXXXXX")
    mkdir "$d/rt"
    printf 'pid=%s\nstart=%s\nrt=%s\ntmux=%s\n' "$1" "$2" "$d/rt" "${d##*/}" > "$d/owner"
    echo "$d"
  }
  gone=$(fake "$dead" 1) mine=$(fake "$live" "$(started "$live")")
  reused=$(fake "$live" 1) kept=$(fake "$dead" 1)
  touch "$kept/kept"
  env "XDG_RUNTIME_DIR=$gone/rt" sleep 300 & orphan=$!
  sweep 2>/dev/null
  [ ! -e "$gone" ] || fail "a dead runner's directory was not swept"
  [ ! -e "$reused" ] || fail "a pid now someone else's kept a dead run's directory"
  st=0; wait "$orphan" || st=$?
  [ "$st" = 143 ] || fail "a dead run's process was not stopped (wait: $st)"
  [ -e "$mine/owner" ] || fail "a live runner's directory was swept"
  [ -e "$kept/kept" ] || fail "a KEEP=1 directory was swept"
  [ -e "$WORK/owner" ] && [ -S "$RT/ranma/1.sock" ] || fail "the sweep touched this run"
  kill "$live"; wait "$live" 2>/dev/null || true
  rm -rf "$mine" "$kept"
  ok "the sweep takes a dead run's leftovers and leaves a live one's"
fi

echo "hako e2e: ok"
