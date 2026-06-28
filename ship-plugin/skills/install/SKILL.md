---
name: install
description: Install or deploy a Claude Code plugin locally via the supported marketplace CLI. Use when the user asks to "install plugin", "deploy plugin", "set up plugin locally", or needs to install/reinstall a plugin from source. Registers the repo as a directory marketplace and installs through `claude plugin install` so it actually loads.
argument-hint: "[plugin-path]"
allowed-tools: ["Bash", "Read", "Write", "Edit"]
---

# Install Plugin

Install a Claude Code plugin from a local source repo so that it **actually loads**.

## CRITICAL: how Claude Code really loads plugins (read this first)

Claude Code resolves **every** plugin as `plugin-name@marketplace-name`. A plugin only
loads if its marketplace is registered in `~/.claude/plugins/known_marketplaces.json`.
There is **no built-in marketplace named `local`**, and the loader does **not** scan
`~/.claude/plugins/local/`.

> **Do NOT** copy files into `~/.claude/plugins/local/<name>` and register
> `"<name>@local"` in `installed_plugins.json` / `settings.json`. That scheme is
> unsupported and produces **"Marketplace local not found"** at load time. This skill
> used to do exactly that and it broke every plugin it installed. Never reintroduce it.

The correct, supported install is: **make the repo a directory marketplace, then install
through the `claude` CLI.** The CLI does the physical copy into `~/.claude/plugins/cache/`
and edits the registries correctly. Do not hand-edit `installed_plugins.json`,
`known_marketplaces.json`, `settings.json`, or fabricate cache copies.

## Installation Sequence

### Step 1: Locate source

```bash
PLUGIN_SRC="${1:-.}"
PLUGIN_SRC="$(cd "$PLUGIN_SRC" && pwd)"   # absolute path
if [ ! -f "$PLUGIN_SRC/.claude-plugin/plugin.json" ]; then
  echo "Error: no plugin.json at $PLUGIN_SRC/.claude-plugin/plugin.json"
  exit 1
fi
```

Read `plugin.json` to get the plugin name and version:

```bash
PLUGIN_NAME=$(python3 -c "import json;print(json.load(open('$PLUGIN_SRC/.claude-plugin/plugin.json'))['name'])")
VERSION=$(python3 -c "import json;print(json.load(open('$PLUGIN_SRC/.claude-plugin/plugin.json')).get('version','0.0.0'))")
```

### Step 2: Ensure the repo is a marketplace

A repo can only be added as a marketplace if it has `.claude-plugin/marketplace.json`.
If it is missing, generate one from `plugin.json` (marketplace name = plugin name,
single plugin entry with `source: "./"`):

```bash
MKT="$PLUGIN_SRC/.claude-plugin/marketplace.json"
if [ ! -f "$MKT" ]; then
  python3 - "$PLUGIN_SRC/.claude-plugin/plugin.json" "$MKT" <<'PY'
import json, sys
pj, out = sys.argv[1], sys.argv[2]
p = json.load(open(pj))
entry = {"name": p["name"], "source": "./"}
for k in ("description","version","author","license","keywords","repository","homepage"):
    if k in p: entry[k] = p[k]
mkt = {
    "name": p["name"],
    "description": p.get("description", p["name"]),
    "owner": p.get("author", {"name": "unknown"}),
    "plugins": [entry],
}
json.dump(mkt, open(out, "w"), indent=2)
print("generated marketplace.json")
PY
fi
MARKETPLACE_NAME=$(python3 -c "import json;print(json.load(open('$MKT'))['name'])")
```

> Note: marketplace name and plugin name may differ (e.g. marketplace `ck-statusline`
> provides plugin `cssl` → installs as `cssl@ck-statusline`). Always read both, never
> assume they match.

### Step 3: Migrate away from any legacy `@local` install

If this plugin was previously installed with the old broken scheme, remove it first so
the two don't coexist:

```bash
if claude plugin list 2>/dev/null | grep -q "${PLUGIN_NAME}@local"; then
  claude plugin uninstall "${PLUGIN_NAME}@local" 2>/dev/null || true
fi
rm -rf "$HOME/.claude/plugins/local/$PLUGIN_NAME" 2>/dev/null || true
```

### Step 4: Register the marketplace (idempotent)

```bash
claude plugin marketplace add "$PLUGIN_SRC"            # "already on disk" is fine
claude plugin marketplace update "$MARKETPLACE_NAME"   # refresh cache from source
```

`marketplace update` re-syncs the cache from the repo, so this is also how a **redeploy
after code changes** takes effect.

### Step 5: Install / reinstall (idempotent)

```bash
claude plugin install "${PLUGIN_NAME}@${MARKETPLACE_NAME}"   # "already installed" is fine
```

If it was already installed and you changed code, Step 4's `marketplace update` already
refreshed the cache; restarting Claude Code applies it.

### Step 6: Verify

```bash
claude plugin list 2>&1 | grep "${PLUGIN_NAME}@${MARKETPLACE_NAME}" \
  && echo "OK: ${PLUGIN_NAME}@${MARKETPLACE_NAME} installed" \
  || echo "FAILED — check 'claude plugin marketplace list' and marketplace.json"
```

### Step 7: Report

```
Installed: <plugin-name> v<version> as <plugin-name>@<marketplace-name>
```

Remind the user to restart Claude Code or run `/reload-plugins`.

## Why the CLI, not hand-copied `@local`

- `claude plugin install` performs the physical copy into `~/.claude/plugins/cache/`
  (cross-OS safe, no symlinks) **and** registers the plugin so the loader finds it.
- Hand-copying to `~/.claude/plugins/local/` skips marketplace registration → the loader
  cannot resolve the plugin → "Marketplace local not found". This was the original bug.
- The CLI is idempotent: re-running `marketplace add` / `install` is safe (exit 0).

## Cross-OS Notes

- The `claude` CLI handles file placement; no manual `cp -r` or `ln -s` needed.
- `python3` is used for JSON edits (portable across macOS, Linux, WSL, Git Bash).
- Quote all paths containing `$HOME` or variables (spaces in Windows usernames).

## Uninstallation

```bash
claude plugin uninstall "${PLUGIN_NAME}@${MARKETPLACE_NAME}"
# Optional: also remove the marketplace registration
claude plugin marketplace remove "$MARKETPLACE_NAME"
# Legacy cleanup, if a prior @local install ever existed:
rm -rf "$HOME/.claude/plugins/local/$PLUGIN_NAME"
```
