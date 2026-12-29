#!/bin/sh
# Double-click this in Finder to build MacTools, install it and open it. It goes
# in ~/Applications, or over the copy in /Applications if there is one. It takes over from the separate btmic app and its guard, and
# from diskhist, removing them.
set -e
cd "$(dirname "$0")"
./build.sh

# Stop whatever is running, only once the new app has built.
pkill -x MacTools 2>/dev/null || true
pkill -x btmic 2>/dev/null || true
pkill -x diskhist 2>/dev/null || true

domain="gui/$(id -u)"
agents="$HOME/Library/LaunchAgents"
if [ -f "$agents/local.btmic-guard.plist" ]; then
  # Carry over whether the guard was on.
  if launchctl print "$domain/local.btmic-guard" >/dev/null 2>&1; then
    launchctl bootout "$domain/local.btmic-guard"
    defaults write local.mactools keepBluetoothMicsOff -bool true
  fi
  rm -f "$agents/local.btmic-guard.plist" "$HOME/.local/bin/btmic-guard"
  echo "Moved the btmic guard into MacTools"
fi
if [ -f "$agents/local.diskhist.plist" ]; then
  launchctl bootout "$domain/local.diskhist" 2>/dev/null || true
  rm -f "$agents/local.diskhist.plist"
fi
rm -rf "$HOME/Applications/btmic.app" "$HOME/Applications/diskhist.app"
rm -f "$HOME/.local/bin/diskhist"

# Each build is signed afresh, so permission to press buttons in System Settings
# has to be given again. Without this the old one stays listed but doesn't work.
tccutil reset Accessibility local.mactools >/dev/null 2>&1 || true

# Logs go in this checkout, ignored by git, for working out what to fix.
defaults write local.mactools logFolder "$PWD/.scratch/logs"

dir="$HOME/Applications"
[ -d /Applications/MacTools.app ] && dir=/Applications
mkdir -p "$dir"
rm -rf "$dir/MacTools.app"
cp -R build/MacTools.app "$dir/"
open "$dir/MacTools.app"
echo "Installed $dir/MacTools.app"
