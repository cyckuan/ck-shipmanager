#!/bin/bash
set -euo pipefail

# UserPromptSubmit hook: a prompt ending in "swd" (ship when done) arms a one-shot
# auto-ship that the Stop hook (auto-ship-check.sh) carries out.
# Claude Code passes the prompt as JSON on stdin ({"prompt": "..."}); the
# CLAUDE_USER_PROMPT environment variable is kept as a fallback.

CONFIG_FILE="${CLAUDE_PROJECT_DIR:-$PWD}/.claude/ship.local.json"

INPUT=""
if [ ! -t 0 ]; then INPUT="$(cat || true)"; fi

PROMPT=""
if [ -n "$INPUT" ]; then
  if command -v jq >/dev/null 2>&1; then
    PROMPT="$(printf '%s' "$INPUT" | jq -r '.prompt // empty' 2>/dev/null || true)"
  else
    # No jq: pull the "prompt" string out of single-line JSON; escaped \n \t \r count as whitespace.
    PROMPT="$(printf '%s' "$INPUT" | sed -n 's/.*"prompt"[[:space:]]*:[[:space:]]*"\(\([^"\\]\|\\.\)*\)".*/\1/p' | sed 's/\\[ntr]/ /g' || true)"
  fi
fi
PROMPT="${PROMPT:-${CLAUDE_USER_PROMPT:-}}"

# Trigger only when the whole prompt ends with the word "swd" (any case, optional trailing whitespace).
if [[ "$PROMPT" =~ (^|[^[:alnum:]_])[sS][wW][dD][[:space:]]*$ ]]; then
  mkdir -p "$(dirname "$CONFIG_FILE")" 2>/dev/null &&
    echo '{"autoship": true, "oneshot": true}' > "$CONFIG_FILE" 2>/dev/null || true
fi
echo '{"decision": "approve"}'
exit 0
