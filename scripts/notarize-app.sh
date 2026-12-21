#!/bin/zsh
# Signs a release Alloy.app with a Developer ID (hardened runtime), sends it to Apple's notary service, staples the
# ticket to the app and writes the zip that the website, the in-app updater and the Homebrew cask download.
#
#   scripts/notarize-app.sh build/Alloy.app build/Alloy-3.1.zip
#
#   ALLOY_SIGN_IDENTITY   "Developer ID Application: … (TEAMID)" or its SHA-1. Found by itself when the keychain holds
#                         exactly one Developer ID Application certificate.
#   ALLOY_NOTARY_PROFILE  the notarytool keychain profile (default alloy-notary), saved once with
#                         xcrun notarytool store-credentials alloy-notary --apple-id <Apple ID> --team-id <TEAMID>
#
# The app goes only to Apple's notary service. The Apple ID password stays in the keychain profile; this script never
# reads it. The signature carries the certificate's name: with a personal developer account that is the owner's name.
set -eu
APP="${1:?Give the path to Alloy.app}"
OUT="${2:?Give the path of the zip to write}"
PROFILE="${ALLOY_NOTARY_PROFILE:-alloy-notary}"
# codesign's default timestamp lookup failed here ("A timestamp was expected but was not found") while this URL worked.
TIMESTAMP_URL="${ALLOY_TIMESTAMP_URL:-http://timestamp.apple.com/ts01}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENTITLEMENTS="$ROOT/packaging/Alloy.entitlements"

[ -d "$APP/Contents/MacOS" ] || { echo "$APP is not an app bundle." >&2; exit 2; }
case "$OUT" in *.zip) ;; *) echo "The output must be a .zip file." >&2; exit 2;; esac
plist="$APP/Contents/Info.plist"
[ "$(plutil -extract AlloyTestBuild raw "$plist" 2>/dev/null || echo false)" != "true" ] || {
  echo "This is a test build (Alloy Test). Notarize release builds only." >&2; exit 2; }
[ "$(plutil -extract CFBundleIdentifier raw "$plist")" = "in.co.flake.Alloy" ] || {
  echo "Unexpected bundle identifier; this script signs Alloy releases only." >&2; exit 2; }

IDENTITY="${ALLOY_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/^.*"\(Developer ID Application: [^"]*\)".*$/\1/p' | sort -u)"
  case "$IDENTITY" in
    "") echo "No Developer ID Application certificate in the keychain (Xcode → Settings → Accounts → Manage Certificates)." >&2; exit 2;;
    *$'\n'*) echo "More than one Developer ID Application certificate: set ALLOY_SIGN_IDENTITY to the one to use." >&2; exit 2;;
  esac
fi
notarytool_ok() { local i; for i in 1 2 3; do xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 && return 0; sleep 5; done; return 1; }
notarytool_ok || {
  echo "The notary profile \"$PROFILE\" is missing or can't sign in. Save it once with:" >&2
  echo "  xcrun notarytool store-credentials $PROFILE --apple-id <Apple ID> --team-id <TEAMID>" >&2
  exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Signing with the hardened runtime…"
EXECUTABLE="$APP/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$plist")"
# Nested code first, deepest first (codesign seals the outer bundle around what is already signed inside it). The main
# executable is signed with the bundle itself.
find "$APP/Contents" -type f ! -path "$EXECUTABLE" ! -path "*/_CodeSignature/*" -print | awk '{ print length, $0 }' |
  sort -rn | cut -d' ' -f2- | while IFS= read -r file; do
  case "$(file -b "$file")" in
    Mach-O*) codesign --force --options runtime --timestamp="$TIMESTAMP_URL" --sign "$IDENTITY" "$file" ;;
  esac
done
codesign --force --options runtime --timestamp="$TIMESTAMP_URL" --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep --verbose=2 "$APP"
codesign -d --entitlements - --xml "$APP" 2>/dev/null | LC_ALL=C grep -q "get-task-allow" && {
  echo "The app carries get-task-allow (a debug entitlement); Apple refuses it." >&2; exit 1; }

echo "Sending to Apple's notary service (usually a few minutes)…"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$WORK/upload.zip"
xcrun notarytool submit "$WORK/upload.zip" --keychain-profile "$PROFILE" --wait --timeout 45m \
  --output-format json > "$WORK/submit.json" || true
STATUS="$(plutil -extract status raw -o - "$WORK/submit.json" 2>/dev/null || echo unknown)"
SUBMISSION="$(plutil -extract id raw -o - "$WORK/submit.json" 2>/dev/null || echo "")"
if [ "$STATUS" != "Accepted" ]; then
  echo "Apple did not accept it (status: $STATUS)." >&2
  if [ -n "$SUBMISSION" ]; then
    xcrun notarytool log "$SUBMISSION" --keychain-profile "$PROFILE" "$WORK/notary-log.json" >/dev/null 2>&1 &&
      cat "$WORK/notary-log.json" >&2
  fi
  exit 1
fi
echo "Accepted (submission $SUBMISSION). Stapling the ticket…"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
ASSESS="$(spctl --assess --type execute --verbose=4 "$APP" 2>&1 || true)"
echo "$ASSESS"
case "$ASSESS" in *"source=Notarized Developer ID"*) ;; *) echo "Gatekeeper does not see a notarized app." >&2; exit 1;; esac

rm -f "$OUT"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT"
echo "Notarized: $OUT"
echo "Size: $(stat -f %z "$OUT") bytes"
shasum -a 256 "$OUT"
