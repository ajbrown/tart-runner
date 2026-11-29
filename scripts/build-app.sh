#!/bin/bash
# Builds a self-contained TartRunner.app into dist/. With --zip, also dist/TartRunner-<version>.zip + .sha256.
#   scripts/build-app.sh [--zip] [version]      (version defaults to `git describe`)
set -euo pipefail
cd "$(dirname "$0")/.."

ZIP=""; [ "${1:-}" = --zip ] && { ZIP=1; shift; }
VERSION="${1:-$(git describe --tags --always --dirty 2>/dev/null || echo 0.0.0)}"
VERSION="${VERSION#v}"

APP=dist/TartRunner.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"/{bin,vm,mcp}

swiftc -O -parse-as-library -target arm64-apple-macos13 menubar/TartRunner.swift -o "$APP/Contents/MacOS/TartRunner"

# Everything the app needs at runtime, so it works without the source checkout.
R="$APP/Contents/Resources"
install -m 755 bin/tart-runner "$R/bin/tart-runner"
install -m 755 vm/rosetta-setup.sh "$R/vm/rosetta-setup.sh"
install -m 755 mcp/server.py "$R/mcp/server.py"
install -m 644 config.example LICENSE "$R/"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>org.tart-runner.menubar</string>
  <key>CFBundleName</key><string>TartRunner</string>
  <key>CFBundleDisplayName</key><string>Tart Runner</string>
  <key>CFBundleExecutable</key><string>TartRunner</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
# Ad-hoc signature. A public release should be Developer ID signed and notarized to pass Gatekeeper cleanly.
codesign --force --deep --sign - "$APP"
echo "built $APP ($VERSION)"

if [ -n "$ZIP" ]; then
  Z="dist/TartRunner-$VERSION.zip"
  rm -f "$Z"; ditto -c -k --keepParent "$APP" "$Z"
  (cd dist && shasum -a 256 "$(basename "$Z")" > "$(basename "$Z").sha256")
  echo "packaged $Z"; cat "$Z.sha256"
fi
