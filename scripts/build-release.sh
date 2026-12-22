#!/bin/zsh

# Builds a Release CodeX Status.app and packages it into a DMG.
#
# Optional environment variables enable signing + notarization:
#   DEVELOPER_ID   "Developer ID Application: Your Name (TEAMID)"  -> codesigns the app
#   NOTARY_PROFILE name of a stored notarytool keychain profile    -> notarizes + staples
#
# Without those, it produces an unsigned DMG suitable for local testing only.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

if [[ -n "${NOTARY_PROFILE:-}" && -z "${DEVELOPER_ID:-}" ]]; then
  echo "NOTARY_PROFILE requires DEVELOPER_ID so the app is signed before notarization." >&2
  exit 1
fi

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p "$ROOT_DIR/.release"
BUILD_DIR="$(mktemp -d "$ROOT_DIR/.release/candidate.XXXXXXXX")"
DERIVED="$BUILD_DIR/DerivedData"
APP_NAME="CodeX Status"
DMG_FILENAME="CodeX-Status.dmg"
DMG_PATH="$BUILD_DIR/$DMG_FILENAME"


echo "==> Generating project"
xcodegen generate >/dev/null

echo "==> Building Distribution"
xcodebuild \
  -project Chime4Breakfast.xcodeproj \
  -scheme Chime4BreakfastApp \
  -configuration Distribution \
  -derivedDataPath "$DERIVED" \
  -destination 'generic/platform=macOS' \
  ONLY_ACTIVE_ARCH=NO ARCHS='arm64 x86_64' \
  build >/dev/null

APP_PATH="$DERIVED/Build/Products/Distribution/$APP_NAME.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Build did not produce $APP_PATH" >&2
  exit 1
fi

[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_PATH/Contents/Info.plist")" == "io.github.cc-jump.codex-status" ]]
lipo "$APP_PATH/Contents/MacOS/Chime4BreakfastApp" -verify_arch arm64 x86_64
codesign --verify --deep --strict "$APP_PATH"

# Xcode registers every built application with LaunchServices. Remove this
# temporary distribution path before signing so it cannot outrank the installed
# app on the release maintainer's Mac.
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
"$LSREGISTER" -u "$APP_PATH" >/dev/null 2>&1 || true

if [[ -n "${DEVELOPER_ID:-}" ]]; then
  echo "==> Code signing with Developer ID"
  codesign --force --options runtime --timestamp \
    --sign "$DEVELOPER_ID" "$APP_PATH"
  codesign --verify --strict --verbose=2 "$APP_PATH"
else
  echo "==> Local test image only. No Developer ID."
fi

echo "==> Creating DMG"
STAGE="$BUILD_DIR/dmg"
mkdir -p "$STAGE"
ditto --norsrc --noextattr "$APP_PATH" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
if diskutil image create from --help >/dev/null 2>&1; then
  diskutil image create from --volumeName "$APP_NAME" --format UDZO "$STAGE" "$DMG_PATH" >/dev/null
else
  hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -format UDZO "$DMG_PATH" >/dev/null
fi
hdiutil verify "$DMG_PATH" >/dev/null

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "==> Notarizing"
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"

  VERIFY_MOUNT="$(mktemp -d "${TMPDIR:-/tmp}/chime4breakfast-release.XXXXXX")"
  cleanup_verification_mount() {
    diskutil eject "$VERIFY_MOUNT" >/dev/null 2>&1 || hdiutil detach "$VERIFY_MOUNT" >/dev/null 2>&1 || true
    rmdir "$VERIFY_MOUNT" >/dev/null 2>&1 || true
  }
  trap cleanup_verification_mount EXIT

  echo "==> Verifying Gatekeeper acceptance"
  if diskutil image attach --help >/dev/null 2>&1; then
    diskutil image attach --readOnly --nobrowse --mountPoint "$VERIFY_MOUNT" "$DMG_PATH" >/dev/null
  else
    hdiutil attach -readonly -nobrowse -mountpoint "$VERIFY_MOUNT" "$DMG_PATH" >/dev/null
  fi
  spctl --assess --type execute --verbose=4 "$VERIFY_MOUNT/$APP_NAME.app"
  cleanup_verification_mount
  trap - EXIT
else
  echo "==> Skipping notarization (set NOTARY_PROFILE to enable)"
fi

CHECKSUM_PATH="$BUILD_DIR/$DMG_FILENAME.sha256"
(
  cd "$BUILD_DIR"
  shasum -a 256 "$DMG_FILENAME" > "$DMG_FILENAME.sha256"
)

echo "Done: $DMG_PATH"
echo "SHA-256: $CHECKSUM_PATH"
