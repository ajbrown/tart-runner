#!/bin/bash
# Builds a self-contained TartRunner.app into dist/.
#   scripts/build-app.sh [--zip] [--notarize] [version]      (version defaults to `git describe`)
#   --zip       also dist/TartRunner-<version>.zip + .sha256
#   --notarize  (implies --zip) submit to Apple, staple the ticket, re-zip. Needs NOTARY_PROFILE, a
#               keychain profile made once with: xcrun notarytool store-credentials <name> ...
# Signs with the first "Developer ID Application" identity in the keychain, or SIGN_IDENTITY;
# ad-hoc when there is none (fine locally, but Gatekeeper blocks downloaded copies).
set -euo pipefail
cd "$(dirname "$0")/.."

ZIP=""; NOTARIZE=""
while [ $# -gt 0 ]; do case "$1" in --zip) ZIP=1 ;; --notarize) ZIP=1; NOTARIZE=1 ;; *) break ;; esac; shift; done
NOTARY_PROFILE="${NOTARY_PROFILE:-tart-runner}"
SIGN_IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | sed -nE 's/.*"(Developer ID Application: [^"]+)".*/\1/p' | head -1)}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
[ -n "$NOTARIZE" ] && [ "$SIGN_IDENTITY" = - ] && { echo "--notarize needs a Developer ID Application identity" >&2; exit 1; }
VERSION="${1:-$(git describe --tags --always --dirty 2>/dev/null || echo 0.0.0)}"
VERSION="${VERSION#v}"
# CFBundleVersion must be plain numbers; a development build's version is "0.2.1-5-gabc1234-dirty".
BUILD=$(grep -oE '^[0-9]+\.[0-9]+(\.[0-9]+)?' <<<"$VERSION" || echo 0.0.0)

APP=dist/TartRunner.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"/{bin,vm,mcp}

swiftc -O -parse-as-library -target arm64-apple-macos13 menubar/TartRunner.swift -o "$APP/Contents/MacOS/TartRunner"

# Everything the app needs at runtime, so it works without the source checkout.
R="$APP/Contents/Resources"
install -m 755 bin/tart-runner "$R/bin/tart-runner"
install -m 755 vm/rosetta-setup.sh "$R/vm/rosetta-setup.sh"
install -m 755 mcp/server.py "$R/mcp/server.py"
install -m 644 config.example LICENSE "$R/"
install -m 644 docs/assets/lettermark.svg "$R/lettermark.svg"   # brand mark for the menu panel
install -m 644 menubar/icon/AppIcon.icns menubar/icon/Assets.car "$R/"   # app icon, made by scripts/make-icon.swift

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.bluminal.tartrunner</string>
  <key>CFBundleName</key><string>TartRunner</string>
  <key>CFBundleDisplayName</key><string>Tart Runner</string>
  <key>CFBundleExecutable</key><string>TartRunner</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026 A.J. Brown. MIT License.</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
if [ "$SIGN_IDENTITY" = - ]; then
  codesign --force --sign - "$APP"
else
  # Hardened runtime and a secure timestamp are required for notarization.
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"
echo "built $APP ($VERSION), signed by: $SIGN_IDENTITY"

Z="dist/TartRunner-$VERSION.zip"
package() {
  rm -f "$Z"; ditto -c -k --keepParent "$APP" "$Z"
  (cd dist && shasum -a 256 "$(basename "$Z")" > "$(basename "$Z").sha256")
}
[ -n "$ZIP" ] && package

if [ -n "$NOTARIZE" ]; then
  echo "submitting to Apple's notary service (usually a few minutes)..."
  out=$(xcrun notarytool submit "$Z" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) || true
  echo "$out" | grep -E 'id:|status:' | tail -2
  if ! grep -q 'status: Accepted' <<<"$out"; then
    id=$(sed -nE 's/^ *id: ([0-9a-f-]+).*/\1/p' <<<"$out" | head -1)
    echo "notarization failed${id:+; details: xcrun notarytool log $id --keychain-profile $NOTARY_PROFILE}" >&2; exit 1
  fi
  xcrun stapler staple -q "$APP" && xcrun stapler validate -q "$APP"
  package   # re-zip so the download carries the stapled ticket
  spctl --assess --type execute -vv "$APP" 2>&1 | sed 's/^/gatekeeper: /'
fi

[ -n "$ZIP" ] && { echo "packaged $Z"; cat "$Z.sha256"; }
exit 0
