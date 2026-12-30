The Homebrew cask is published in [ajbrown/homebrew-tap](https://github.com/ajbrown/homebrew-tap) at `Casks/tart-runner.rb`. Its source is [`tart-runner.rb`](tart-runner.rb) here: edit that, not the tap.

It updates itself. When a release is published here, the [`update-homebrew-cask`](../../.github/workflows/update-homebrew-cask.yml) workflow downloads the release's zip and `.sha256`, checks that they match, copies `tart-runner.rb` from the release's tag with the `version` and `sha256` filled in, and pushes to the tap. So a change to the cask ships with the app version it was written for.

Homebrew keeps a copy of the cask at install time and uses that copy's `uninstall` steps for the next upgrade. A change to those steps therefore first takes effect on the upgrade *after* the one that installs it.

Pre-releases are skipped. To re-run the workflow for a tag, use **Run workflow** on that workflow's page, or:

```bash
gh workflow run update-homebrew-cask -R ajbrown/tart-runner -f tag=v1.2.3
```

It needs the `HOMEBREW_TAP_TOKEN` secret: a fine-grained token with **Contents: read and write** on `ajbrown/homebrew-tap` only.
