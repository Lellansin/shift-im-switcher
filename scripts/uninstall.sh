#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${APP_DIR:-$HOME/Applications/ShiftIMSwitcher.app}"
PLIST_LABEL="com.lellansin.shift-im-switcher"
PLIST_PATH="$HOME/Library/LaunchAgents/$PLIST_LABEL.plist"
UID_NUM="$(id -u)"

echo "Unloading LaunchAgent..."
launchctl bootout "gui/$UID_NUM/$PLIST_LABEL" 2>/dev/null || true

echo "Removing plist and app bundle..."
rm -f "$PLIST_PATH"
rm -rf "$APP_DIR"

echo "Uninstalled ShiftIMSwitcher cleanly."
