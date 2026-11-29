The Homebrew cask lives in [ajbrown/homebrew-tap](https://github.com/ajbrown/homebrew-tap) at `Casks/tart-runner.rb`.

It updates itself. When a release is published here, the [`update-homebrew-cask`](../../.github/workflows/update-homebrew-cask.yml) workflow downloads the release's zip and `.sha256`, checks that they match, sets the cask's `version` and `sha256`, and pushes to the tap. Pre-releases are skipped. To re-run it for a tag, use **Run workflow** on that workflow's page, or:

```bash
gh workflow run update-homebrew-cask -R ajbrown/tart-runner -f tag=v1.2.3
```

It needs the `HOMEBREW_TAP_TOKEN` secret: a fine-grained token with **Contents: read and write** on `ajbrown/homebrew-tap` only.
