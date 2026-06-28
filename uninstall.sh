#!/bin/bash
set -euo pipefail

# Uninstall the `ship` plugin via the supported Claude Code CLI.
# Also cleans up any legacy "ship@local" install from the old (broken) scheme.

PLUGIN_NAME="ship"
MARKETPLACE_NAME="ck-shipmanager"

echo "Uninstalling $PLUGIN_NAME..."

if command -v claude >/dev/null 2>&1; then
  for key in "${PLUGIN_NAME}@${MARKETPLACE_NAME}" "${PLUGIN_NAME}@local"; do
    if claude plugin list 2>/dev/null | grep -q "$key"; then
      claude plugin uninstall "$key" 2>/dev/null && echo "  Uninstalled $key" || true
    fi
  done
else
  echo "  'claude' CLI not found — skipping CLI uninstall"
fi

# Legacy cleanup: remove stale local copy from the old @local scheme.
LEGACY_DIR="$HOME/.claude/plugins/local/$PLUGIN_NAME"
if [ -e "$LEGACY_DIR" ]; then
  rm -rf "$LEGACY_DIR"
  echo "  Removed legacy $LEGACY_DIR"
fi

echo "Done. Restart Claude Code to complete removal."
