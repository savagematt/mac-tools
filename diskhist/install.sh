#!/bin/sh
# Builds diskhist.app into ~/Applications, links the command into ~/.local/bin
# and installs the login agent that takes a snapshot each day.
# Run with --uninstall to remove them (snapshots are kept).
set -e
cd "$(dirname "$0")"
LABEL=local.diskhist
APP="$HOME/Applications/diskhist.app"
BIN="$APP/Contents/MacOS/diskhist"
LINK="$HOME/.local/bin/diskhist"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/diskhist.log"

if [ "$1" = "--uninstall" ]; then
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -rf "$APP"
  rm -f "$LINK" "$PLIST"
  echo "Removed diskhist. Snapshots are still in ~/Library/Application Support/diskhist"
  exit 0
fi

swift build -c release
built="$(swift build -c release --show-bin-path)/diskhist"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$(dirname "$LINK")" "$(dirname "$PLIST")"
cp "$built" "$BIN"
cp Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"
ln -sf "$BIN" "$LINK"

# It wakes hourly and does nothing once the day has a snapshot, so a Mac that
# was off or asleep catches up.
cat > "$PLIST" <<PLIST_END
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>$BIN</string><string>scan</string><string>--if-due</string></array>
<key>RunAtLoad</key><true/>
<key>StartInterval</key><integer>3600</integer>
<key>ProcessType</key><string>Background</string>
<key>LowPriorityIO</key><true/>
<key>StandardOutPath</key><string>$LOG</string>
<key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
PLIST_END
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed $APP; the first snapshot is being taken now."
echo "Give it Full Disk Access in System Settings > Privacy & Security, or sizes will be low."
