#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="${APP_DIR:-$HOME/Applications/ShiftIMSwitcher.app}"
BIN_PATH="$APP_DIR/Contents/MacOS/ShiftIMSwitcher"
PLIST_DIR="$HOME/Library/LaunchAgents"
PLIST_LABEL="com.lellansin.shift-im-switcher"
PLIST_PATH="$PLIST_DIR/$PLIST_LABEL.plist"
LOG_PATH="${LOG_PATH:-$HOME/.local/state/shift-im-switcher.log}"

ENGLISH_ID="${ENGLISH_ID:-com.apple.keylayout.ABC}"
CHINESE_ID="${CHINESE_ID:-com.bytedance.inputmethod.doubaoime.pinyin}"
CANDIDATE_OWNER="${CANDIDATE_OWNER:-豆包输入法,DoubaoIme}"
MAX_TAP_MS="${MAX_TAP_MS:-350}"
COMMIT_DELAY_MS="${COMMIT_DELAY_MS:-25}"

echo "[1/4] Compiling ShiftIMSwitcher..."
mkdir -p "$APP_DIR/Contents/MacOS" "$PLIST_DIR" "$(dirname "$LOG_PATH")"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"

swiftc -O \
    -framework AppKit \
    -framework Carbon \
    -framework CoreGraphics \
    "$ROOT_DIR/Sources/main.swift" \
    -o "$BIN_PATH"

echo "[2/4] Ad-hoc signing $APP_DIR..."
codesign --force --deep --sign - --identifier "$PLIST_LABEL" "$APP_DIR" >/dev/null

echo "[3/4] Writing LaunchAgent plist to $PLIST_PATH..."
python3 - "$PLIST_PATH" "$PLIST_LABEL" "$BIN_PATH" "$ENGLISH_ID" "$CHINESE_ID" "$CANDIDATE_OWNER" "$MAX_TAP_MS" "$COMMIT_DELAY_MS" "$LOG_PATH" <<'PY'
import plistlib
import sys

_, plist_path, label, bin_path, english_id, chinese_id, candidate_owner, max_tap_ms, commit_delay_ms, log_path = sys.argv

payload = {
    "Label": label,
    "LimitLoadToSessionType": "Aqua",
    "ProgramArguments": [
        bin_path,
        "--english", english_id,
        "--chinese", chinese_id,
        "--candidate-owner", candidate_owner,
        "--max-tap-ms", max_tap_ms,
        "--commit-delay-ms", commit_delay_ms,
    ],
    "RunAtLoad": True,
    "KeepAlive": {"SuccessfulExit": False},
    "StandardOutPath": log_path,
    "StandardErrorPath": log_path,
}

with open(plist_path, "wb") as f:
    plistlib.dump(payload, f, fmt=plistlib.FMT_XML, sort_keys=False)
PY
plutil -lint "$PLIST_PATH" >/dev/null

echo "[4/4] Loading LaunchAgent..."
UID_NUM="$(id -u)"
launchctl bootout "gui/$UID_NUM/$PLIST_LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$UID_NUM" "$PLIST_PATH"

echo ""
echo "Installed successfully!"
echo "  App:  $APP_DIR"
echo "  Log:  $LOG_PATH"
echo ""
echo "Next steps:"
echo "  1. Disable the IME's own built-in 'Shift to switch Chinese/English' toggle."
echo "  2. Enable ShiftIMSwitcher in System Settings -> Privacy & Security -> Accessibility."
echo "     (It polls every 1.5s and activates automatically once granted.)"
