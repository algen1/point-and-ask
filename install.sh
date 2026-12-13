#!/bin/bash
# For Hammerspoon users: installs Point and Ask into ~/.hammerspoon and builds the voice helper.
# Most people should download Point and Ask.app from the Releases page instead.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HS="$HOME/.hammerspoon"

if [ ! -d /Applications/Hammerspoon.app ]; then
  echo "Hammerspoon isn't installed. Install it first:  brew install --cask hammerspoon"
  exit 1
fi
if ! command -v claude >/dev/null && [ ! -x "$HOME/.local/bin/claude" ]; then
  echo "Note: Claude Code wasn't found."
  echo "      The small chat window and voice calls need it: https://claude.com/claude-code"
fi

mkdir -p "$HS/voice"
cp "$HERE"/point-and-ask*.lua "$HS/"
cp "$HERE"/voice/PointAskVoice.swift "$HERE"/voice/build.sh "$HERE"/voice/kokoro-server.py "$HERE"/voice/install-bella.sh "$HS/voice/"
chmod +x "$HS/voice/build.sh" "$HS/voice/install-bella.sh"

if [ ! -f "$HS/init.lua" ]; then
  cp "$HERE/init.example.lua" "$HS/init.lua"
  echo "Created ~/.hammerspoon/init.lua"
elif ! grep -q 'point-and-ask' "$HS/init.lua"; then
  printf '\n-- Point and Ask\npointAndAsk = require("point-and-ask")\npointAndAsk.init()\n' >> "$HS/init.lua"
  echo "Added Point and Ask to your existing ~/.hammerspoon/init.lua"
fi

echo "Building the voice helper…"
"$HS/voice/build.sh"

open -a Hammerspoon
echo
echo "Done. Grant Hammerspoon Accessibility and Screen Recording in"
echo "System Settings → Privacy & Security, then press Ctrl + Option + Space."
echo "For Bella's voice in calls: menu bar icon → Voice settings… → Install."
