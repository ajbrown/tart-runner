The published copy of this cask lives in [ajbrown/homebrew-tap](https://github.com/ajbrown/homebrew-tap) at `Casks/tart-runner.rb`.

On each release, update `version` and `sha256` (from `dist/TartRunner-<version>.zip.sha256`) in both places, then check it:

```bash
brew style --cask ajbrown/tap/tart-runner
brew audit --cask --strict --online ajbrown/tap/tart-runner
```
