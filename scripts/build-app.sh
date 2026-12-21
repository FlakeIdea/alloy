#!/bin/sh
# Builds build/Alloy.app from the Swift package using only the Command Line Tools.
# The bundle is ad-hoc signed for local use; scripts/release.sh signs and notarises it for downloads.
#   ALLOY_COMPONENTS_URL  where the app finds components.json (the game engine download), see package-runtime.sh
#   ALLOY_FEEDBACK_URL    where "Did the game work well?" answers go (server/feedback); empty for a build that keeps them
#   ALLOY_VERSION         version number, such as 1.0 (dotted numbers only: update checks compare it), default 0.1.0
#   ALLOY_STAGE           a word shown after the version, such as Beta; empty for none
#   ALLOY_TEST_BUILD      1 for "Alloy Test": its own bundle ID and data folder (Application Support/Alloy Test), and
#                         no updates, reports or engine downloads, so it never touches the regular Alloy
#   ALLOY_TEST_NAME       the name a test build shows instead of "Alloy Test", such as Alloy; its bundle ID and data
#                         folder stay the test build's
#   ALLOY_SIGN_IDENTITY   a signing certificate (its name or SHA-1) instead of ad hoc signing, and ALLOY_SIGN_KEYCHAIN
#                         the keychain it is in. A test build signed by the same certificate each time keeps the macOS
#                         permissions it was given, such as access to an external drive; an ad hoc build is a new app
#                         to macOS every time
set -e
cd "$(dirname "$0")/.."
sign() {
  if [ -n "${ALLOY_SIGN_KEYCHAIN:-}" ]; then codesign --force --sign "${ALLOY_SIGN_IDENTITY:--}" --keychain "$ALLOY_SIGN_KEYCHAIN" "$1"
  else codesign --force --sign "${ALLOY_SIGN_IDENTITY:--}" "$1"; fi
}
CONFIG="${1:-release}"
# Source paths are written relative to the repository, so the app carries no user name or folder of the Mac it was built on.
# One universal app: Apple silicon and Intel Macs. ALLOY_ARCHS=arm64 builds for this Mac only, faster while working.
ARCHS="${ALLOY_ARCHS:-arm64 x86_64}"
SLICES=""
for ARCH in $ARCHS; do
  swift build -c "$CONFIG" --product Alloy --triple "$ARCH-apple-macosx14.0" -Xswiftc -file-prefix-map -Xswiftc "$PWD=."
  BIN="$(swift build -c "$CONFIG" --triple "$ARCH-apple-macosx14.0" --show-bin-path)"
  # Relative to the repository, so a folder name with spaces can't split the list.
  SLICES="$SLICES ${BIN#"$PWD"/}/Alloy"
done
APP=build/Alloy.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# shellcheck disable=SC2086
lipo -create $SLICES -output "$APP/Contents/MacOS/Alloy"
# Debug symbols point at the build folder's object files; strip them.
strip -S -x "$APP/Contents/MacOS/Alloy"
if LC_ALL=C grep -q -e "$HOME" -e "$PWD" "$APP/Contents/MacOS/Alloy"; then
  echo "The app still contains a path from this Mac ($HOME)." >&2; exit 1
fi
# The helper libraries too, once they are in (checked at the end of this script).
check_no_paths() { if LC_ALL=C grep -rq -a -e "$HOME" -e "$PWD" "$APP/Contents"; then echo "The app still contains a path from this Mac ($HOME)." >&2; exit 1; fi; }
# The Metal guard Alloy loads into games on D3DMetal (helpers/metal-guard, MetalGuard.swift). Games run as x86_64
# under Rosetta; arm64 is for native engines. No ARC and no Objective-C runtime at link time: see the source.
mkdir -p "$APP/Contents/Frameworks"
clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fno-objc-arc -Wall -Wextra -Werror -O2 -dynamiclib \
  -Wl,-U,_dlopen_from -install_name @rpath/libAlloyMetalGuard.dylib \
  -o "$APP/Contents/Frameworks/libAlloyMetalGuard.dylib" helpers/metal-guard/AlloyMetalGuard.m
strip -S -x "$APP/Contents/Frameworks/libAlloyMetalGuard.dylib"
sign "$APP/Contents/Frameworks/libAlloyMetalGuard.dylib"
# Alloy's frame generation (helpers/frame-gen, AlloyFrameGeneration.swift): the loader, like the Metal guard, and the
# generator it loads from the same folder when a game with frame generation on opens Apple's GPU driver.
clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fno-objc-arc -Wall -Wextra -Werror -O2 -dynamiclib \
  -Wl,-U,_dlopen_from -install_name @rpath/libAlloyFrameGen.dylib \
  -o "$APP/Contents/Frameworks/libAlloyFrameGen.dylib" helpers/frame-gen/AlloyFrameGen.m
clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fobjc-arc -Wall -Wextra -Werror -O2 -dynamiclib \
  -framework Foundation -framework Metal -framework QuartzCore -framework CoreGraphics \
  -install_name @rpath/libAlloyFrameGenCore.dylib \
  -o "$APP/Contents/Frameworks/libAlloyFrameGenCore.dylib" helpers/frame-gen/AlloyFrameGenCore.m
for lib in libAlloyFrameGen.dylib libAlloyFrameGenCore.dylib; do
  strip -S -x "$APP/Contents/Frameworks/$lib"
  sign "$APP/Contents/Frameworks/$lib"
done
# cnc-ddraw (MIT, CncDDraw.swift): DirectDraw for old 2D games, the release's ddraw.dll unchanged, with its licence and
# Alloy's settings file (fullscreen=true, shader=Bicubic). A Windows DLL, copied into a game's environment when it runs.
cp -R Resources/cnc-ddraw "$APP/Contents/Resources/cnc-ddraw"
# Anti-cheat verdicts and Proton report counts (scripts/build-compat-data.py; licences in its NOTICE.md).
cp -R Resources/compat "$APP/Contents/Resources/compat"
# App icon: Resources/AppIcon.png is drawn by scripts/make-icon.swift.
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
# The build number is the commit count: a plain number, never a Git label people would see.
VERSION="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
SHORT_VERSION="${ALLOY_VERSION:-0.1.0}"
case "$SHORT_VERSION" in *[!0-9.]*) echo "ALLOY_VERSION must be dotted numbers, such as 1.0; put words like Beta in ALLOY_STAGE" >&2; exit 2;; esac
STAGE="${ALLOY_STAGE-}"
case "$STAGE" in *[!A-Za-z0-9\ ]*) echo "ALLOY_STAGE may hold only letters, digits and spaces" >&2; exit 2;; esac
# Where the app finds the game engine. flake.co.in publishes components.json, which points at the engine wherever it is
# hosted, so the engine can move without a new app. Set ALLOY_COMPONENTS_URL= (empty) for a build without one.
# Alloy 3.0 reads components-3.json: Alloy 2.1.4 and older offer the first engine in components.json, so that list
# keeps the engine they were tested with, and 3.0's engine (DirectX 10, 11 and 12) is listed only for 3.0 and later.
COMPONENTS_URL="${ALLOY_COMPONENTS_URL-https://flake.co.in/alloy/components-3.json}"
case "$COMPONENTS_URL" in ""|https://*|http://127.0.0.1*|http://localhost*) ;; *) echo "ALLOY_COMPONENTS_URL must be https://" >&2; exit 2;; esac
FEEDBACK_URL="${ALLOY_FEEDBACK_URL-https://flake.co.in/api/feedback}"
case "$FEEDBACK_URL" in ""|https://*|http://127.0.0.1*|http://localhost*) ;; *) echo "ALLOY_FEEDBACK_URL must be https://" >&2; exit 2;; esac
case "${ALLOY_TEST_NAME-}" in *[!A-Za-z0-9.\ ]*) echo "ALLOY_TEST_NAME may hold only letters, digits, dots and spaces" >&2; exit 2;; esac
NAME=Alloy BUNDLE_ID="${ALLOY_BUNDLE_ID:-in.co.flake.Alloy}" TEST_BUILD=false LINK_SCHEME=alloy
if [ "${ALLOY_TEST_BUILD-}" = 1 ]; then
  NAME="${ALLOY_TEST_NAME:-Alloy Test}" BUNDLE_ID="${ALLOY_BUNDLE_ID:-in.co.flake.Alloy.test}" TEST_BUILD=true COMPONENTS_URL="" FEEDBACK_URL=""
  LINK_SCHEME=alloy-test
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>Alloy</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$SHORT_VERSION</string>
  <key>AlloyVersionStage</key><string>$STAGE</string>
  <key>AlloyComponentsURL</key><string>$COMPONENTS_URL</string>
  <key>AlloyFeedbackURL</key><string>$FEEDBACK_URL</string>
  <key>AlloyTestBuild</key><$TEST_BUILD/>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHumanReadableCopyright</key><string>© $(date +%Y) Flake</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>$BUNDLE_ID.play</string>
    <key>CFBundleURLSchemes</key><array><string>$LINK_SCHEME</string></array>
  </dict><dict>
    <key>CFBundleURLName</key><string>$BUNDLE_ID.store-sign-in</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>CFBundleURLSchemes</key><array><string>battlenet</string><string>blizzard</string></array>
  </dict></array>
  <key>NSMicrophoneUsageDescription</key><string>A game you play in Alloy wants to use your microphone, for example for voice chat. Alloy itself never records anything.</string>
  <key>NSCameraUsageDescription</key><string>A game you play in Alloy wants to use your camera. Alloy itself never uses it.</string>
  <key>NSLocalNetworkUsageDescription</key><string>Games you start in Alloy find and join other players on your local network, for LAN and local co-op play.</string>
</dict>
</plist>
PLIST
sign "$APP"
echo "Built $APP"
check_no_paths
