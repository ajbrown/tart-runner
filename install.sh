#!/bin/bash
# Builds the menu bar app into ~/Applications and links the CLI onto PATH. Re-run after edits.
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p ~/.local/bin ~/.config/tart-runner
chmod +x bin/tart-runner mcp/server.py
ln -sf "$PWD/bin/tart-runner" ~/.local/bin/tart-runner
[ -f ~/.config/tart-runner/config ] || cp config.example ~/.config/tart-runner/config

APP=~/Applications/TartRunner.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -parse-as-library menubar/TartRunner.swift -o "$APP/Contents/MacOS/TartRunner"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>org.tart-runner.menubar</string>
  <key>CFBundleName</key><string>TartRunner</string>
  <key>CFBundleExecutable</key><string>TartRunner</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
codesign --force --sign - "$APP"
echo "Installed $APP and ~/.local/bin/tart-runner"
echo "Edit ~/.config/tart-runner/config, then: open $APP"
