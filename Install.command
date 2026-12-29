#!/bin/sh
# Double-click this in Finder to build MacTools, install it and open it. It goes
# in ~/Applications, or over the copy in /Applications if there is one. It takes over from the separate btmic app and its guard, and
# from diskhist, removing them.
set -e
cd "$(dirname "$0")"
./build.sh
mkdir -p .scratch/logs
./sign.sh build/MacTools.app 2>&1 | tee .scratch/logs/sign.log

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

# Logs go in this checkout, ignored by git, for working out what to fix.
defaults write local.mactools logFolder "$PWD/.scratch/logs"

dir="$HOME/Applications"
[ -d /Applications/MacTools.app ] && dir=/Applications
mkdir -p "$dir"
# Permissions carry over if the new app meets the old one's signing requirement.
# Otherwise they stay listed in System Settings but don't work, so clear them.
if [ -d "$dir/MacTools.app" ]; then
  requirement=$(codesign -d -r- "$dir/MacTools.app" 2>/dev/null | sed -n 's/^#* *designated => //p')
  if [ -z "$requirement" ] || ! codesign --verify -R="$requirement" build/MacTools.app 2>/dev/null; then
    tccutil reset Accessibility local.mactools >/dev/null 2>&1 || true
    tccutil reset SystemPolicyAllFiles local.mactools >/dev/null 2>&1 || true
    echo "Grant Full Disk Access and Accessibility again: this build is signed differently"
  fi
fi
rm -rf "$dir/MacTools.app"
cp -R build/MacTools.app "$dir/"
open "$dir/MacTools.app"
echo "Installed $dir/MacTools.app"
