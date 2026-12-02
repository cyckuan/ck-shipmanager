#!/bin/bash
set -euo pipefail

CONFIG_FILE="${CLAUDE_PROJECT_DIR:-$PWD}/.claude/ship.local.json"

# If no config or autoship not enabled, approve stop normally
if [ ! -f "$CONFIG_FILE" ]; then
  echo '{"decision": "approve"}'
  exit 0
fi

if command -v jq >/dev/null 2>&1; then
  enabled=$(jq -r '.autoship // false' "$CONFIG_FILE" 2>/dev/null || echo false)
else
  enabled=$(grep -q '"autoship".*true' "$CONFIG_FILE" 2>/dev/null && echo "true" || echo "false")
fi
if [ "$enabled" != "true" ]; then
  echo '{"decision": "approve"}'
  exit 0
fi

# A oneshot (armed by "swd") is used up by the first Stop after it, whether or not
# there is anything to ship, so it cannot fire in a later, unrelated turn.
if command -v jq >/dev/null 2>&1; then
  oneshot=$(jq -r '.oneshot // false' "$CONFIG_FILE" 2>/dev/null || echo false)
else
  oneshot=$(grep -q '"oneshot".*true' "$CONFIG_FILE" 2>/dev/null && echo "true" || echo "false")
fi
if [ "$oneshot" = "true" ]; then
  echo '{"autoship": false, "oneshot": false}' > "$CONFIG_FILE"
fi

# Check for uncommitted changes (not a git repo: nothing to ship)
if ! changes=$(git status --porcelain -uall 2>/dev/null); then
  echo '{"decision": "approve"}'
  exit 0
fi
# Ignore this hook's own state file, which would otherwise always count as a change.
changes=$(printf '%s\n' "$changes" | grep -v -E '^.. "?\.claude/ship\.local\.json"?$' || true)
if [ -z "$changes" ]; then
  echo '{"decision": "approve"}'
  exit 0
fi

# There are uncommitted changes and autoship is on — block stop so Claude ships first
echo '{"decision": "block", "reason": "Auto-ship is enabled and there are uncommitted changes. Execute the ship sequence (git add, commit with type:description format, pull --rebase, push) before stopping."}'

exit 0
