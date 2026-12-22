#!/bin/zsh
# Read each configuration once. Avoid a broken pipe on large Xcode logs.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodegen generate >/dev/null
verify_configuration() {
  local config="$1" expected_id="$2" expected_name="$3" report
  report="$(xcodebuild -project Chime4Breakfast.xcodeproj -scheme Chime4BreakfastApp \
    -destination 'generic/platform=macOS' -configuration "$config" -showBuildSettings -json)"
  printf '%s' "$report" | python3 -c '
import json, sys
config, bundle_id, name = sys.argv[1:]
app = next(row["buildSettings"] for row in json.load(sys.stdin) if row["target"]=="Chime4BreakfastApp")
for key, expected in {
    "PRODUCT_BUNDLE_IDENTIFIER": bundle_id,
    "PRODUCT_NAME": name, "INFOPLIST_KEY_CFBundleDisplayName": name,
    "INFOPLIST_KEY_LSUIElement": "YES"
}.items():
    if app.get(key) != expected:
        raise SystemExit(f"{config} {key}: expected {expected!r}, got {app.get(key)!r}")
if config in ("Distribution","Release") and app.get("ENABLE_HARDENED_RUNTIME") != "YES":
    raise SystemExit("Missing hardened runtime")
print(config, name, bundle_id, app.get("CURRENT_PROJECT_VERSION"))
' "$config" "$expected_id" "$expected_name"
}

verify_configuration Debug io.github.cc-jump.codex-status.dev "CodeX Status Dev"
for config in Release Distribution; do
  verify_configuration "$config" io.github.cc-jump.codex-status "CodeX Status"
done
