#!/bin/sh
# Copies bump-moonlight into ~/.local/bin.
set -e
cd "$(dirname "$0")"
mkdir -p "$HOME/.local/bin"
install -m 755 bump-moonlight "$HOME/.local/bin/bump-moonlight"
echo "Installed ~/.local/bin/bump-moonlight"
