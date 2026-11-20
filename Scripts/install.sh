#!/bin/bash
# Build (release), install the shim + app, and launch the app.
# Touches: ~/.claude-sessions-monitor/, one marked block in ~/.zshrc, ~/Applications/ClaudeSessionsMonitor.app
# Never touches Claude Code itself or ~/.claude/settings.json.  Undo: ~/.claude-sessions-monitor/bin/csm uninstall
set -euo pipefail
cd "$(dirname "$0")/.."

Scripts/build.sh release
build/release/csm-tests
build/release/csm install --app build/release/app.noindex/ClaudeSessionsMonitor.app
open "$HOME/Applications/ClaudeSessionsMonitor.app"
