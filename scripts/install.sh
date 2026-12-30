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
cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$PLIST_LABEL</string>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProgramArguments</key>
    <array>
        <string>$BIN_PATH</string>
        <string>--english</string>
        <string>$ENGLISH_ID</string>
        <string>--chinese</string>
        <string>$CHINESE_ID</string>
        <string>--candidate-owner</string>
        <string>$CANDIDATE_OWNER</string>
        <string>--max-tap-ms</string>
        <string>$MAX_TAP_MS</string>
        <string>--commit-delay-ms</string>
        <string>$COMMIT_DELAY_MS</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>StandardOutPath</key>
    <string>$LOG_PATH</string>
    <key>StandardErrorPath</key>
    <string>$LOG_PATH</string>
</dict>
</plist>
EOF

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
