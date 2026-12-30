#!/bin/bash
# Checks a built app's icon, Info.plist and signature.
# Run: bash tests/app.sh [path/to/TartRunner.app]
# With no path it builds dist/TartRunner.app as a development version first (replacing what's there).
set -uo pipefail
cd "$(dirname "$0")/.."
APP="${1:-}"
fails=0
check() { # <name> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected [$2], got [$3]"; fails=$((fails + 1)); fi
}
key() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null; }

if [ -z "$APP" ]; then
  APP=dist/TartRunner.app
  scripts/build-app.sh 0.1.1-5-ge7de6f8-dirty >/dev/null || { echo "FAIL  build"; exit 1; }
  check "development build keeps its full version" "0.1.1-5-ge7de6f8-dirty" "$(key CFBundleShortVersionString)"
  check "development build number is numeric" "0.1.1" "$(key CFBundleVersion)"
fi

check "Info.plist is valid" "0" "$(plutil -lint "$APP/Contents/Info.plist" >/dev/null 2>&1; echo $?)"
for k in CFBundleIdentifier CFBundleName CFBundleExecutable CFBundlePackageType CFBundleShortVersionString \
         CFBundleInfoDictionaryVersion CFBundleDevelopmentRegion CFBundleSupportedPlatforms:0 CFBundleIconFile \
         CFBundleIconName NSHumanReadableCopyright LSApplicationCategoryType NSPrincipalClass LSMinimumSystemVersion; do
  check "Info.plist has $k" "yes" "$([ -n "$(key "$k")" ] && echo yes || echo no)"
done
check "CFBundleVersion is numeric" "yes" "$([[ "$(key CFBundleVersion)" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] && echo yes || echo "$(key CFBundleVersion)")"
check "bundle ID is unchanged" "com.bluminal.tartrunner" "$(key CFBundleIdentifier)"
check "stays a menu bar app" "true" "$(key LSUIElement)"
R="$APP/Contents/Resources"
check "icon file is an icns" "icns" "$(head -c 4 "$R/$(key CFBundleIconFile).icns" 2>/dev/null)"
check "icon has every size, 16 to 1024" "10" "$(T=$(mktemp -d); iconutil -c iconset "$R/$(key CFBundleIconFile).icns" -o "$T/i.iconset" 2>/dev/null; ls "$T/i.iconset" 2>/dev/null | wc -l | tr -d ' '; rm -rf "$T")"
check "layered icon is bundled" "yes" "$([ -s "$R/Assets.car" ] && echo yes || echo no)"
check "signature is valid" "0" "$(codesign --verify --strict --deep "$APP" >/dev/null 2>&1; echo $?)"

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
