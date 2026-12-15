#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_ROOT="${SCRIPT_DIR:h}"
STAGING="$PROJECT_ROOT/build/dmg-root"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PROJECT_ROOT/Resources/Info.plist")"
DMG_PATH="$PROJECT_ROOT/build/Audify-$VERSION.dmg"

"$SCRIPT_DIR/build-app.sh"

if [[ "$STAGING" != "$PROJECT_ROOT/build/dmg-root" || "$DMG_PATH" != "$PROJECT_ROOT/build/Audify-$VERSION.dmg" ]]; then
  print -u2 "Unexpected installer output path. Packaging stopped."
  exit 1
fi
if [[ -e "$STAGING" ]]; then
  /bin/rm -rf "$STAGING"
fi
/bin/mkdir -p "$STAGING"
/usr/bin/ditto "$PROJECT_ROOT/build/Audify.app" "$STAGING/Audify.app"
/bin/ln -s /Applications "$STAGING/Applications"
if [[ -e "$DMG_PATH" ]]; then
  /bin/rm -f "$DMG_PATH"
fi
/usr/bin/hdiutil create -volname "Audify" -srcfolder "$STAGING" -ov -format UDZO "$DMG_PATH"
/bin/rm -rf "$STAGING"
print "Installer ready at $DMG_PATH"
