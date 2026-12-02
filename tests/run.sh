#!/bin/bash
# Test suite for ck-shipmanager: the two hook scripts and install/uninstall.
# Prints "ok  <check>" or "FAIL <check>" per check; exits non-zero on any failure.
# Runs entirely in a temp dir: fake `claude` CLI, throwaway git repos with a local
# bare remote, a temp HOME. No network, no real ~/.claude, no real plugin installs.
# (The legacy-directory cleanup in install/uninstall is not exercised: the workspace
# guard hook forbids creating that directory, even in a temp HOME.)
#
#   bash tests/run.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS="$ROOT/ship-plugin/scripts"
T="$(mktemp -d "${TMPDIR:-/tmp}/ck-shipmanager-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.email test@example.invalid
git config --global user.name test
git config --global init.defaultBranch main
unset CLAUDE_USER_PROMPT CLAUDE_PROJECT_DIR

PASS=0; FAILS=0
ok()   { echo "ok  $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL $1"; FAILS=$((FAILS + 1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }
nogrep() { ! grep "$@"; }
jqq() { jq "$@" >/dev/null; }

# A bin dir holding only the named system tools, so `command -v claude|jq` can be controlled.
mkbin() {
  local d="$1"; shift; mkdir -p "$d"
  for t in bash sh cat dirname sed grep rm mkdir git env "$@"; do
    local p; p="$(command -v "$t")" && ln -sf "$p" "$d/$t"
  done
}
mkbin "$T/bin-base"
mkbin "$T/bin-jq" jq

# Fake claude CLI: logs argv; `plugin list` prints $FAKE_LIST.
mkdir -p "$T/fake"
cat > "$T/fake/claude" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_LOG"
if [ "$1 $2" = "plugin list" ]; then printf '%s\n' "${FAKE_LIST:-}"; fi
exit 0
EOF
chmod +x "$T/fake/claude"

########## swd-detect.sh (UserPromptSubmit hook) ##########
swd() {  # swd <project-dir> <stdin-json> [env-prompt]
  local proj="$1" input="$2"
  if [ $# -ge 3 ]; then
    printf '%s' "$input" | env CLAUDE_PROJECT_DIR="$proj" CLAUDE_USER_PROMPT="$3" PATH="$T/bin-jq" bash "$SCRIPTS/swd-detect.sh"
  else
    printf '%s' "$input" | env CLAUDE_PROJECT_DIR="$proj" PATH="${SWD_PATH:-$T/bin-jq}" bash "$SCRIPTS/swd-detect.sh"
  fi
}
cfg_of() { cat "$1/.claude/ship.local.json" 2>/dev/null; }

P="$T/swd1"; mkdir -p "$P"
out=$(swd "$P" '{"prompt":"fix the bug swd"}')
check "swd: stdin prompt ending in swd approves" [ "$out" = '{"decision": "approve"}' ]
check "swd: stdin prompt ending in swd arms oneshot autoship" [ "$(cfg_of "$P")" = '{"autoship": true, "oneshot": true}' ]

P="$T/swd2"; mkdir -p "$P"; swd "$P" '{"prompt":"refactor it SWD  \n"}' >/dev/null
check "swd: uppercase with trailing whitespace/newline triggers" [ -f "$P/.claude/ship.local.json" ]

P="$T/swd3"; mkdir -p "$P"; out=$(swd "$P" '{"prompt":"tell me about swd please"}')
check "swd: swd mid-prompt does not trigger" [ ! -e "$P/.claude/ship.local.json" ]
check "swd: non-trigger still approves" [ "$out" = '{"decision": "approve"}' ]

P="$T/swd4"; mkdir -p "$P"; swd "$P" '{"prompt":"rename to xswd"}' >/dev/null
check "swd: word ending in swd (xswd) does not trigger" [ ! -e "$P/.claude/ship.local.json" ]

P="$T/swd5"; mkdir -p "$P"; swd "$P" '{"prompt":"step one swd\nthen explain the plan"}' >/dev/null
check "swd: swd ending an inner line of a multi-line prompt does not trigger" [ ! -e "$P/.claude/ship.local.json" ]

P="$T/swd6"; mkdir -p "$P"; swd "$P" '' 'do it swd' >/dev/null
check "swd: legacy CLAUDE_USER_PROMPT env still works" [ -f "$P/.claude/ship.local.json" ]

P="$T/swd7"; mkdir -p "$P"; out=$(SWD_PATH="$T/bin-base" swd "$P" '{"prompt":"all done swd"}'); rc=$?
check "swd: works without jq (fallback parser)" [ $rc -eq 0 -a -f "$P/.claude/ship.local.json" ]

P="$T/swd8"; mkdir -p "$P"; out=$(swd "$P" 'not json at all'); rc=$?
check "swd: malformed stdin approves without error" [ $rc -eq 0 -a "$out" = '{"decision": "approve"}' -a ! -e "$P/.claude/ship.local.json" ]

P="$T/swd9"; mkdir -p "$P"
out=$(cd "$P" && printf '{"prompt":"x swd"}' | env -u CLAUDE_PROJECT_DIR PATH="$T/bin-jq" bash "$SCRIPTS/swd-detect.sh" 2>/dev/null); rc=$?
check "swd: unset CLAUDE_PROJECT_DIR still approves (exit 0)" [ $rc -eq 0 -a "$out" = '{"decision": "approve"}' ]
check "swd: unset CLAUDE_PROJECT_DIR falls back to the working dir" [ -f "$P/.claude/ship.local.json" ]

########## auto-ship-check.sh (Stop hook) ##########
mkrepo() {  # throwaway repo with a local bare remote
  local r="$1"
  git init -q --bare "$r.remote.git"
  git init -q "$r"; git -C "$r" remote add origin "$r.remote.git"
  echo hi > "$r/a.txt"; git -C "$r" add a.txt; git -C "$r" commit -qm init; git -C "$r" push -q -u origin main 2>/dev/null
}
stop() {  # stop <repo> [path]
  (cd "$1" && env CLAUDE_PROJECT_DIR="$1" PATH="${2:-$T/bin-jq}" bash "$SCRIPTS/auto-ship-check.sh")
}
setcfg() { mkdir -p "$1/.claude"; echo "$2" > "$1/.claude/ship.local.json"; }

R="$T/r1"; mkrepo "$R"; echo change >> "$R/a.txt"
out=$(stop "$R")
check "stop: no config approves even with changes" [ "$out" = '{"decision": "approve"}' ]

setcfg "$R" '{"autoship": false}'; out=$(stop "$R")
check "stop: autoship false approves" [ "$out" = '{"decision": "approve"}' ]

R="$T/r2"; mkrepo "$R"; mkdir -p "$R/.claude"; echo '.claude/' > "$R/.gitignore"
git -C "$R" add .gitignore; git -C "$R" commit -qm ignore
setcfg "$R" '{"autoship": true}'; out=$(stop "$R")
check "stop: autoship on, clean tree approves" [ "$out" = '{"decision": "approve"}' ]

echo change >> "$R/a.txt"; out=$(stop "$R")
check "stop: autoship on, dirty tree blocks" grep -q '"decision": "block"' <<<"$out"
check "stop: block output is valid JSON with a reason" jqq -e '.reason | length > 0' <<<"$out"
check "stop: persistent autoship keeps its config" grep -q '"autoship": true' "$R/.claude/ship.local.json"

setcfg "$R" '{"autoship": true, "oneshot": true}'; out=$(stop "$R")
check "stop: oneshot blocks once" grep -q '"decision": "block"' <<<"$out"
check "stop: oneshot resets config after blocking" [ "$(cat "$R/.claude/ship.local.json")" = '{"autoship": false, "oneshot": false}' ]
out=$(stop "$R")
check "stop: after oneshot reset, next stop approves" [ "$out" = '{"decision": "approve"}' ]

setcfg "$R" '{"autoship": true, "oneshot": true}'; out=$(stop "$R" "$T/bin-base")
check "stop: no-jq fallback blocks on dirty tree" grep -q '"decision": "block"' <<<"$out"
check "stop: no-jq fallback resets oneshot" grep -q '"autoship": false' "$R/.claude/ship.local.json"

R="$T/r5"; mkrepo "$R"; setcfg "$R" '{"autoship": true, "oneshot": true}'
out=$(stop "$R")
check "stop: oneshot on a clean tree approves" [ "$out" = '{"decision": "approve"}' ]
check "stop: oneshot on a clean tree is used up" grep -q '"autoship": false' "$R/.claude/ship.local.json"
echo later >> "$R/a.txt"
check "stop: used-up oneshot does not ship a later turn" [ "$(stop "$R")" = '{"decision": "approve"}' ]

R="$T/r6"; mkrepo "$R"; setcfg "$R" '{"autoship": true}'; mkdir -p "$R/.claude/x"; echo y > "$R/.claude/x/other"
check "stop: other files under .claude/ still count as changes" grep -q '"decision": "block"' <<<"$(stop "$R")"

R="$T/r3"; mkrepo "$R"; setcfg "$R" '{"autoship": true}'; echo new > "$R/new.txt"
check "stop: untracked file counts as uncommitted" grep -q '"decision": "block"' <<<"$(stop "$R")"

# Error cases: malformed config, project that is not a git repo.
R="$T/r4"; mkrepo "$R"; echo change >> "$R/a.txt"; setcfg "$R" '{autoship: true,,'
out=$(stop "$R" 2>/dev/null); rc=$?
check "stop: malformed config approves with exit 0" [ $rc -eq 0 -a "$out" = '{"decision": "approve"}' ]

N="$T/notgit"; mkdir -p "$N"; setcfg "$N" '{"autoship": true}'
out=$(cd "$N" && env CLAUDE_PROJECT_DIR="$N" PATH="$T/bin-jq" GIT_CEILING_DIRECTORIES="$T" bash "$SCRIPTS/auto-ship-check.sh" 2>/dev/null); rc=$?
check "stop: non-git project approves with exit 0" [ $rc -eq 0 -a "$out" = '{"decision": "approve"}' ]

########## install.sh ##########
FB="$T/bin-fake"; mkbin "$FB"; ln -sf "$T/fake/claude" "$FB/claude"
export FAKE_LOG="$T/claude.log"

: > "$FAKE_LOG"
out=$(env PATH="$FB" FAKE_LIST="ship@local  1.0" bash "$ROOT/install.sh" 2>&1); rc=$?
check "install: exits 0 with fake claude" [ $rc -eq 0 ]
check "install: removes legacy ship@local install" grep -qx 'plugin uninstall ship@local' "$FAKE_LOG"
check "install: adds repo as marketplace" grep -qx "plugin marketplace add $ROOT" "$FAKE_LOG"
check "install: updates marketplace ck-shipmanager" grep -qx 'plugin marketplace update ck-shipmanager' "$FAKE_LOG"
check "install: installs ship@ck-shipmanager" grep -qx 'plugin install ship@ck-shipmanager' "$FAKE_LOG"
order=$(grep -n -e 'marketplace add' -e '^plugin install' "$FAKE_LOG" | cut -d: -f1 | tr '\n' ' ')
check "install: marketplace add happens before install" [ "$order" = "3 5 " ]

: > "$FAKE_LOG"; env PATH="$FB" FAKE_LIST="" bash "$ROOT/install.sh" >/dev/null 2>&1
check "install: no legacy uninstall when none present" nogrep -q 'uninstall' "$FAKE_LOG"

out=$(env PATH="$T/bin-base" bash "$ROOT/install.sh" 2>&1); rc=$?
check "install: missing claude CLI fails with exit 1" [ $rc -eq 1 ]
check "install: missing claude CLI explains why" grep -q "'claude' CLI not found" <<<"$out"

mkdir -p "$T/bare-repo"; cp "$ROOT/install.sh" "$T/bare-repo/"
: > "$FAKE_LOG"; out=$(env PATH="$FB" bash "$T/bare-repo/install.sh" 2>&1); rc=$?
check "install: missing marketplace.json fails with exit 1" [ $rc -eq 1 ]
check "install: missing marketplace.json calls no claude command" [ ! -s "$FAKE_LOG" ]

########## uninstall.sh ##########
: > "$FAKE_LOG"
out=$(env PATH="$FB" FAKE_LIST=$'ship@ck-shipmanager 0.1.1\nship@local 0.1.0' bash "$ROOT/uninstall.sh" 2>&1); rc=$?
check "uninstall: exits 0" [ $rc -eq 0 ]
check "uninstall: uninstalls ship@ck-shipmanager" grep -qx 'plugin uninstall ship@ck-shipmanager' "$FAKE_LOG"
check "uninstall: uninstalls legacy ship@local" grep -qx 'plugin uninstall ship@local' "$FAKE_LOG"

: > "$FAKE_LOG"; env PATH="$FB" FAKE_LIST="other@x 1.0" bash "$ROOT/uninstall.sh" >/dev/null 2>&1
check "uninstall: nothing installed means no uninstall calls" nogrep -q 'uninstall' "$FAKE_LOG"

out=$(env PATH="$T/bin-base" bash "$ROOT/uninstall.sh" 2>&1); rc=$?
check "uninstall: without claude CLI exits 0" [ $rc -eq 0 ]
check "uninstall: without claude CLI says it skipped" grep -q "skipping CLI uninstall" <<<"$out"

########## manifests ##########
check "manifest: hooks.json is valid JSON" jqq -e . "$ROOT/ship-plugin/hooks/hooks.json"
for s in $(jq -r '.. | .command? // empty' "$ROOT/ship-plugin/hooks/hooks.json" | grep -o 'scripts/[a-z-]*\.sh'); do
  check "manifest: hook script $s exists" [ -f "$ROOT/ship-plugin/$s" ]
done
mv=$(jq -r '.plugins[0].version' "$ROOT/.claude-plugin/marketplace.json")
pv=$(jq -r '.version' "$ROOT/ship-plugin/.claude-plugin/plugin.json")
check "manifest: marketplace and plugin versions match ($mv)" [ "$mv" = "$pv" ]
src=$(jq -r '.plugins[0].source' "$ROOT/.claude-plugin/marketplace.json")
check "manifest: marketplace source dir has plugin.json" [ -f "$ROOT/$src/.claude-plugin/plugin.json" ]
for f in install.sh uninstall.sh ship-plugin/scripts/swd-detect.sh ship-plugin/scripts/auto-ship-check.sh; do
  check "syntax: bash -n $f" bash -n "$ROOT/$f"
done

echo "---"
echo "$PASS passed, $FAILS failed"
[ "$FAILS" -eq 0 ]
