#!/bin/bash
# Developer install from a source checkout: builds the app into ~/Applications and links the
# checkout's CLI onto PATH, so CLI edits take effect without a rebuild. End users download a release instead.
set -euo pipefail
cd "$(dirname "$0")"

scripts/build-app.sh
rm -rf ~/Applications/TartRunner.app
mkdir -p ~/Applications ~/.local/bin
ditto dist/TartRunner.app ~/Applications/TartRunner.app
ln -sf "$PWD/bin/tart-runner" ~/.local/bin/tart-runner
echo "Installed ~/Applications/TartRunner.app and ~/.local/bin/tart-runner -> $PWD/bin/tart-runner"
echo "Open the app to finish setup: open ~/Applications/TartRunner.app"
