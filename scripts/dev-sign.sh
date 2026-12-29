#!/bin/bash
# Sign Warmth.app with a stable identity so its code signature, and any
# macOS grant tied to it, stays the same across rebuilds. Ad-hoc signing ("-")
# changes the signature every time.
# The download zip stays ad-hoc. This script is for the local app you test.
set -euo pipefail

app="${1:?app bundle}"
identity="${WARMTH_SIGN_IDENTITY:-}"

if [[ -z "$identity" ]]; then
  identity="$(security find-identity -v -p codesigning | awk '/"Apple Development:/ && !found { print $2; found = 1 }' || true)"
fi
if [[ -z "$identity" ]]; then
  identity="-"
fi

if [[ -f "$app/Contents/Helpers/warmth" ]]; then
  codesign --force --options runtime --sign "$identity" "$app/Contents/Helpers/warmth"
fi

if [[ "${DEBUG:-0}" == "1" ]]; then
  entitlements="$(mktemp -t warmth-entitlements.XXXXXX)"
  trap 'rm -f "$entitlements"' EXIT
  cat > "$entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.get-task-allow</key>
  <true/>
</dict>
</plist>
PLIST
  codesign --force --options runtime --entitlements "$entitlements" --sign "$identity" "$app"
else
  codesign --force --options runtime --sign "$identity" "$app"
fi

if [[ "$identity" == "-" ]]; then
  echo "dev-sign: ad-hoc signature."
else
  echo "dev-sign: signed with a stable Apple Development identity."
fi
