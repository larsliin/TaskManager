#!/bin/zsh
# Builds a Release TaskManager.app and packages it as a drag-to-Applications DMG
# ("Taskmanager.app" inside) with a custom background, positioned icons and a volume icon.
#
# Usage: scripts/installer/make-installer.sh [options]
#   --output DIR            Where to write the DMG (default: releases/ in the repo, tracked by git)
#   --sign "IDENTITY"       Codesigning identity, e.g. "Developer ID Application: Name (TEAMID)".
#                           Default: ad-hoc ("-"), which triggers Gatekeeper on other Macs.
#   --notary-profile NAME   notarytool keychain profile; notarizes and staples the DMG.
#                           Requires --sign with a Developer ID identity.
#   --skip-layout           Don't script Finder to lay out the window (for headless runs).
set -euo pipefail

TARGET_NAME="TaskManager"                 # Xcode target/scheme and built product name
SCHEME="TaskManager"
APP_NAME="Taskmanager"                # user-facing name: bundle name in the DMG and volume name
DMG_BASENAME="Taskmanager"
SCRIPT_DIR=${0:A:h}
REPO_ROOT=${SCRIPT_DIR:h:h}

OUTPUT_DIR="$REPO_ROOT/releases"
IDENTITY="-"
NOTARY_PROFILE=""
SKIP_LAYOUT=0
while (( $# )); do
    case "$1" in
        --output) OUTPUT_DIR="$2"; shift 2 ;;
        --sign) IDENTITY="$2"; shift 2 ;;
        --notary-profile) NOTARY_PROFILE="$2"; shift 2 ;;
        --skip-layout) SKIP_LAYOUT=1; shift ;;
        *) echo "Unknown option: $1" >&2; exit 64 ;;
    esac
done
if [[ -n "$NOTARY_PROFILE" && "$IDENTITY" == "-" ]]; then
    echo "error: --notary-profile requires --sign with a Developer ID identity" >&2
    exit 64
fi

WORK=$(mktemp -d -t nm-installer)
VOLUME="/Volumes/$APP_NAME"
cleanup() {
    [[ -d "$VOLUME" ]] && hdiutil detach "$VOLUME" -quiet -force 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

step() { print -P "%F{blue}==>%f $1"; }

# Refuse to start if a volume with the same name is already mounted; Finder scripting would
# target the wrong disk.
if [[ -d "$VOLUME" ]]; then
    echo "error: $VOLUME is already mounted. Eject it first." >&2
    exit 1
fi

# 1. Build a Release app. Signing happens in step 2 so that Xcode's automatic signing
#    (which needs a team) isn't required.
step "Building $APP_NAME (Release)"
xcodebuild -project "$REPO_ROOT/$TARGET_NAME.xcodeproj" -scheme "$SCHEME" -configuration Release \
    -derivedDataPath "$WORK/build" CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" \
    clean build >"$WORK/build.log" 2>&1 || { tail -40 "$WORK/build.log"; echo "error: build failed" >&2; exit 1; }
APP="$WORK/build/Build/Products/Release/$TARGET_NAME.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")

# 2. Re-sign with hardened runtime. Ad-hoc builds pick up the debug-only get-task-allow
#    entitlement, which must never ship, so strip it.
step "Signing app (identity: $IDENTITY)"
codesign -d --entitlements :- "$APP" >"$WORK/entitlements.plist" 2>/dev/null
/usr/libexec/PlistBuddy -c "Delete :com.apple.security.get-task-allow" "$WORK/entitlements.plist" 2>/dev/null || true
TIMESTAMP_FLAG="--timestamp=none"
[[ "$IDENTITY" != "-" ]] && TIMESTAMP_FLAG="--timestamp"
codesign --force --deep --options runtime $TIMESTAMP_FLAG --entitlements "$WORK/entitlements.plist" -s "$IDENTITY" "$APP"
codesign --verify --strict "$APP"

# 3. Stage the disk image contents.
step "Staging installer contents"
STAGE="$WORK/stage"
mkdir -p "$STAGE/.background"
swift "$SCRIPT_DIR/background.swift" "$STAGE/.background/background.png" "$APP_NAME" "$VERSION"
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

# 4. Writable image, then lay it out in Finder. hdiutil -srcfolder drops .VolumeIcon.icns,
#    so the volume icon is copied in after mounting.
step "Creating disk image"
RW_DMG="$WORK/rw.dmg"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size 100m "$RW_DMG" -quiet
hdiutil attach "$RW_DMG" -readwrite -noverify -noautoopen -quiet

if (( SKIP_LAYOUT )); then
    echo "warning: skipping Finder layout; the window will use default icon positions" >&2
else
    step "Laying out installer window (Finder may ask for Automation permission)"
    osascript <<EOF || echo "warning: Finder layout failed; the DMG will work but look plain" >&2
tell application "Finder"
  tell disk "$APP_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 800, 548}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.png"
    set position of item "$APP_NAME.app" of container window to {150, 190}
    set position of item "Applications" of container window to {450, 190}
    update without registering applications
    delay 2
    close
  end tell
end tell
EOF
fi
# Volume icon goes in after the Finder pass; added before it, it doesn't survive into the image.
if [[ -f "$APP/Contents/Resources/AppIcon.icns" ]]; then
    cp "$APP/Contents/Resources/AppIcon.icns" "$VOLUME/.VolumeIcon.icns"
    xcrun SetFile -a C "$VOLUME"
    chflags hidden "$VOLUME/.VolumeIcon.icns"
else
    echo "warning: app has no AppIcon.icns; volume will use the default disk icon" >&2
fi
chflags hidden "$VOLUME/.background"
rm -rf "$VOLUME/.fseventsd"
sync
hdiutil detach "$VOLUME" -quiet

# 5. Compress, sign, optionally notarize.
step "Compressing"
mkdir -p "$OUTPUT_DIR"
OUT="$OUTPUT_DIR/$DMG_BASENAME-$VERSION.dmg"
rm -f "$OUT"
hdiutil convert "$RW_DMG" -format ULFO -o "$OUT" -quiet
codesign --force -s "$IDENTITY" $TIMESTAMP_FLAG "$OUT"

if [[ -n "$NOTARY_PROFILE" ]]; then
    step "Notarizing (this can take a few minutes)"
    xcrun notarytool submit "$OUT" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$OUT"
    spctl --assess --type open --context context:primary-signature -v "$OUT"
fi

step "Verifying"
hdiutil verify "$OUT" -quiet
echo "Created $OUT ($(du -h "$OUT" | cut -f1)), version $VERSION"
[[ "$IDENTITY" == "-" ]] && echo "note: ad-hoc signed and not notarized; other Macs will show a Gatekeeper warning on first launch"
exit 0
