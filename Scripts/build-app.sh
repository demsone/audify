#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_ROOT="${SCRIPT_DIR:h}"
FULL_XCODE="/Applications/Xcode.app/Contents/Developer"
APP_PATH="$PROJECT_ROOT/build/Audify.app"

if [[ ! -d "$FULL_XCODE" ]]; then
  print -u2 "Audify needs the full Xcode app for this first local build. Install Xcode from the App Store, then open Launch Audify.command again."
  exit 1
fi

export DEVELOPER_DIR="$FULL_XCODE"
cd "$PROJECT_ROOT"

print "Building Audify…"
xcrun swift build -c release
BIN_PATH="$(xcrun swift build -c release --show-bin-path)"
if [[ ! -x "$BIN_PATH/Audify" ]]; then
  print -u2 "The Audify binary was not created. Open this folder in Xcode and try the build again."
  exit 1
fi

if [[ "$APP_PATH" != "$PROJECT_ROOT/build/Audify.app" ]]; then
  print -u2 "Unexpected app output path. Build stopped."
  exit 1
fi

if [[ -e "$APP_PATH" ]]; then
  /bin/rm -rf "$APP_PATH"
fi
/bin/mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
/usr/bin/ditto "$BIN_PATH/Audify" "$APP_PATH/Contents/MacOS/Audify"
/usr/bin/ditto "$PROJECT_ROOT/Resources/Info.plist" "$APP_PATH/Contents/Info.plist"
/usr/bin/ditto "$PROJECT_ROOT/Resources/Engine" "$APP_PATH/Contents/Resources/Engine"

ICONSET="$PROJECT_ROOT/build/Audify.iconset"
if [[ "$ICONSET" != "$PROJECT_ROOT/build/Audify.iconset" ]]; then
  print -u2 "Unexpected icon output path. Build stopped."
  exit 1
fi
if [[ -e "$ICONSET" ]]; then
  /bin/rm -rf "$ICONSET"
fi
ICON_MAKER="$PROJECT_ROOT/build/IconMaker"
xcrun swiftc "$PROJECT_ROOT/Tools/IconMaker.swift" -o "$ICON_MAKER" -framework AppKit
"$ICON_MAKER" "$ICONSET"
/bin/rm -f "$ICON_MAKER"
/usr/bin/iconutil -c icns "$ICONSET" -o "$APP_PATH/Contents/Resources/Audify.icns"
/bin/rm -rf "$ICONSET"

/usr/bin/codesign --force --deep --sign - "$APP_PATH"
/usr/bin/codesign --verify --deep --strict "$APP_PATH"
print "Audify is ready at $APP_PATH"
