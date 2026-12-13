#!/bin/bash
# Builds "Point and Ask.app" from this folder: a renamed copy of Hammerspoon (MIT licence)
# with the Point and Ask code, the speech helper and its own icon inside it.
#   ./build-app.sh                         builds and installs into /Applications
#   NO_INSTALL=~/Desktop/X.app ./build-app.sh   builds to that path only
# Needs Hammerspoon in /Applications and Apple's Command Line Tools.
set -euo pipefail

SRC="${SRC:-$(cd "$(dirname "$0")" && pwd)}"
HSAPP="/Applications/Hammerspoon.app"
OUT="${OUT:-/Applications/Point and Ask.app}"
ID="local.pointandask.app"
NAME="Point and Ask"

[ -d "$HSAPP" ] || { echo "Needs $HSAPP to build from"; exit 1; }
[ -f "$SRC/assets/AppIcon.icns" ] || { echo "Missing assets/AppIcon.icns"; exit 1; }

WORK="$(mktemp -d)"
APP="$WORK/$NAME.app"
ditto "$HSAPP" "$APP"

# The Point and Ask code, inside the app.
R="$APP/Contents/Resources/pointask"
mkdir -p "$R/voice"
for f in point-and-ask point-and-ask-chat point-and-ask-voice point-and-ask-kokoro point-and-ask-settings; do
  cp "$SRC/$f.lua" "$R/"
done
cp "$SRC/voice/kokoro-server.py" "$SRC/voice/install-bella.sh" "$R/voice/"
chmod +x "$R/voice/install-bella.sh"

# The speech-recognition helper, built from source into the app.
OUT="$APP/Contents/Resources/PointAskVoice.app" "$SRC/voice/build.sh" >/dev/null
cat > "$R/init.lua" <<'LUA'
-- Point and Ask (packaged app). Code lives next to this file.
local dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")
hs.configdir = dir
package.path = dir .. "/?.lua;" .. package.path

hs.dockIcon(false)                 -- menu bar only
hs.menuIcon(false)                 -- hide the engine's own menu icon
hs.consoleOnTop(false)
hs.uploadCrashData(false)
pcall(hs.automaticallyCheckForUpdates, false)

-- Developer option: lets the `hs` command line tool drive the app.
if hs.settings.get("pointAsk.devIPC") then require("hs.ipc") end
pointAndAsk = require("point-and-ask")
pointAndAsk.init()
LUA

# Name, identity, icon; no Dock icon, no updater, no URL or document handling.
mv "$APP/Contents/MacOS/Hammerspoon" "$APP/Contents/MacOS/$NAME"

# Point the engine's startup file at the bundled code, so it works on any Mac.
CORE="$APP/Contents/Resources/extensions/hs/_coresetup.lua"
/usr/bin/python3 - "$CORE" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "  local modpath, frameworkspath, prettypath, fullpath, configdir, docstringspath, hasinitfile, autoload_extensions = ...\n"
assert anchor in s, "Hammerspoon startup file changed; update build-app.sh"
s = s.replace(anchor, anchor + """  do -- Point and Ask: use the code inside this app
    local res = debug.getinfo(1, "S").source:match("^@(.*)/extensions/hs/_coresetup%.lua$")
    if res then
      configdir = res .. "/pointask"; fullpath = configdir .. "/init.lua"; prettypath = fullpath; hasinitfile = true
    end
  end
""", 1)
open(p, "w").write(s)
PY2
cp "$SRC/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
PL="$APP/Contents/Info.plist"
plutil -replace CFBundleExecutable -string "$NAME" "$PL"
plutil -replace CFBundleIdentifier -string "$ID" "$PL"
plutil -replace CFBundleName -string "$NAME" "$PL"
plutil -replace CFBundleDisplayName -string "$NAME" "$PL"
plutil -replace CFBundleIconFile -string "AppIcon" "$PL"
plutil -replace LSUIElement -bool true "$PL"
plutil -replace CFBundleShortVersionString -string "${VERSION:-2.0}" "$PL"
plutil -replace NSHumanReadableCopyright -string "Point and Ask is MIT licensed. Built on Hammerspoon (MIT)." "$PL"
plutil -replace SUEnableAutomaticChecks -bool false "$PL"
for k in CFBundleIconName SUFeedURL SUPublicEDKey CFBundleURLTypes CFBundleDocumentTypes NSServices; do
  plutil -remove "$k" "$PL" 2>/dev/null || true
done

# Sign it (ad hoc: no Apple developer certificate), keeping the microphone entitlement.
codesign -d --entitlements :- "$HSAPP" > "$WORK/ents.plist" 2>/dev/null
codesign --force --deep --sign - --entitlements "$WORK/ents.plist" "$APP"

# Clear the config path setting from earlier builds (the app finds its code itself now).
defaults delete "$ID" MJConfigFile 2>/dev/null || true
defaults write "$ID" MJShowDockIconKey -bool false
defaults write "$ID" MJShowMenuIconKey -bool false
defaults write "$ID" HSUploadCrashData -bool false
defaults write "$ID" SUEnableAutomaticChecks -bool false
defaults write "$ID" HSOpenConsoleOnDockClickKey -bool false

# Swap in the new build.
if [ -n "${NO_INSTALL:-}" ]; then mv "$APP" "$NO_INSTALL"; rm -rf "$WORK"; echo "Built: $NO_INSTALL"; exit 0; fi
if pgrep -f "$OUT/Contents/MacOS/" >/dev/null; then
  osascript -e "tell application id \"$ID\" to quit" 2>/dev/null || pkill -f "$OUT/Contents/MacOS/" || true
  sleep 1
fi
rm -rf "$OUT"
mv "$APP" "$OUT"
rm -rf "$WORK"
echo "Built: $OUT"
