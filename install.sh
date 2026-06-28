#!/bin/bash
set -euo pipefail

# Install the `ship` plugin via the supported Claude Code marketplace CLI.
#
# IMPORTANT: Do NOT copy into ~/.claude/plugins/local/ and register "ship@local".
# Claude Code resolves every plugin as plugin@marketplace; there is no built-in
# "local" marketplace, so that scheme fails to load with "Marketplace local not
# found". The repo IS a directory marketplace (.claude-plugin/marketplace.json),
# so we register it and install through the CLI, which copies into the plugin
# cache and updates the registries correctly.

PLUGIN_NAME="ship"
MARKETPLACE_NAME="ck-shipmanager"
REPO_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ ! -f "$REPO_DIR/.claude-plugin/marketplace.json" ]; then
  echo "Error: marketplace.json not found at $REPO_DIR/.claude-plugin/marketplace.json"
  exit 1
fi

if ! command -v claude >/dev/null 2>&1; then
  echo "Error: 'claude' CLI not found on PATH. Install Claude Code first."
  exit 1
fi

echo "Installing $PLUGIN_NAME via marketplace $MARKETPLACE_NAME..."

# Migrate away from any legacy broken @local install.
if claude plugin list 2>/dev/null | grep -q "${PLUGIN_NAME}@local"; then
  echo "  Removing legacy ${PLUGIN_NAME}@local install"
  claude plugin uninstall "${PLUGIN_NAME}@local" 2>/dev/null || true
fi
rm -rf "$HOME/.claude/plugins/local/$PLUGIN_NAME" 2>/dev/null || true

# Register + refresh the marketplace (both idempotent, exit 0 if already present).
claude plugin marketplace add "$REPO_DIR" 2>&1 | sed 's/^/  /'
claude plugin marketplace update "$MARKETPLACE_NAME" 2>&1 | sed 's/^/  /'

# Install (idempotent — "already installed" is fine).
claude plugin install "${PLUGIN_NAME}@${MARKETPLACE_NAME}" 2>&1 | sed 's/^/  /'

echo "Done. Restart Claude Code or run /reload-plugins to activate /ship."
