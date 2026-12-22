#!/bin/zsh
# Same local and CI entry point. Only use isolated build products.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
if [[ "${sdk%%.*}" -lt 26 ]]; then
  echo "Select Xcode with the macOS 26 SDK or newer." >&2
  exit 1
fi
python3 scripts/check-localization.py
cmp LICENSE Sources/Chime4BreakfastApp/Resources/Notices/Chime-MIT.txt
cmp THIRD_PARTY_LICENSES/Codex-Status-Bar-MIT.txt Sources/Chime4BreakfastApp/Resources/Notices/Codex-Status-Bar-MIT.txt
./Tests/BuildIdentityTests.sh

derived="$PWD/.build/verification"
common=(-project Chime4Breakfast.xcodeproj -scheme Chime4BreakfastApp
        -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived")
xcodebuild "${common[@]}" -parallel-testing-enabled NO -enableCodeCoverage YES test
xcodebuild "${common[@]}" -configuration Release build
app="$derived/Build/Products/Release/CodeX Status.app"
codesign --verify --deep --strict "$app"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == io.github.cc-jump.codex-status ]]
echo "Release build and local checks passed."
