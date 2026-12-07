#!/bin/zsh
# Builds the app, installs it to ~/Applications and registers the Quick Look extension.
set -euo pipefail
cd "${0:A:h}/.."

DERIVED=~/Library/Developer/Xcode/DerivedData/LTspiceQuickLook-cli
CONFIG=${CONFIG:-Release}
APP_NAME="LTspice Quick Look.app"
DEST=~/Applications/$APP_NAME
EXT_ID=com.jmatlick.LTspiceQuickLook.Preview
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

xcodegen generate --quiet
xcodebuild -project LTspiceQuickLook.xcodeproj -scheme LTspiceQuickLook -configuration "$CONFIG" \
  -derivedDataPath "$DERIVED" build -quiet

BUILT="$DERIVED/Build/Products/$CONFIG/$APP_NAME"
mkdir -p ~/Applications
rm -rf "$DEST"
ditto "$BUILT" "$DEST"

# Only the installed copy should provide the extension.
for stale in "$DERIVED"/Build/Products/*/"$APP_NAME"; do
  [[ -d "$stale" ]] && "$LSREGISTER" -u "$stale" 2>/dev/null || true
done
"$LSREGISTER" -f -R "$DEST"
pluginkit -a "$DEST/Contents/PlugIns/LTspicePreview.appex"
pluginkit -e use -i "$EXT_ID"
qlmanage -r >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true

echo "Installed $DEST"
pluginkit -m -v -i "$EXT_ID" || true
