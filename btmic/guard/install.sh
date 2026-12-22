#!/bin/sh
# Builds the guard and installs it as a login agent (local.btmic-guard).
# The guard keeps Bluetooth mics off the default input, so headphones stay
# out of call mode. Run with --uninstall to remove it.
set -e
cd "$(dirname "$0")"
LABEL=local.btmic-guard
BIN="$HOME/.local/bin/btmic-guard"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/btmic-guard.log"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [ "$1" = "--uninstall" ]; then
  rm -f "$BIN" "$PLIST"
  echo "Removed the guard"
  exit 0
fi

mkdir -p "$(dirname "$BIN")" "$(dirname "$PLIST")"
swiftc -O main.swift -o "$BIN"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>$BIN</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>StandardOutPath</key><string>$LOG</string>
<key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
EOF
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed the guard; it logs each switch to $LOG"
