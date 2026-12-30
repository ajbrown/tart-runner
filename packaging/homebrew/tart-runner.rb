# The source of Casks/tart-runner.rb in ajbrown/homebrew-tap. The update-homebrew-cask workflow copies
# this file there on each release and fills in the version and sha256 below; edit it here, not in the tap.
cask "tart-runner" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/ajbrown/tart-runner/releases/download/v#{version}/TartRunner-#{version}.zip"
  name "Tart Runner"
  desc "Run GitHub Actions jobs in throwaway Tart VMs alongside your other runners"
  homepage "https://ajbrown.github.io/tart-runner/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "TartRunner.app"
  binary "#{appdir}/TartRunner.app/Contents/Resources/bin/tart-runner"

  # Homebrew runs these steps for `brew upgrade` and `brew reinstall` as well as `brew uninstall`.
  # The hook returns at once, waits for Homebrew to finish, and stops the runners (deleting their
  # VMs and GitHub registrations) only if the app is then gone. An upgrade leaves them running.
  uninstall early_script: {
              executable:   "#{appdir}/TartRunner.app/Contents/Resources/bin/tart-runner",
              args:         ["uninstall-hook"],
              must_succeed: false,
            },
            quit:         "com.bluminal.tartrunner"

  zap trash: [
    "~/.config/tart-runner",
    "~/Library/Application Support/tart-runner",
    "~/Library/LaunchAgents/org.tart-runner.*.plist",
    "~/Library/Logs/tart-runner.log",
  ]

  caveats <<~EOS
    Open Tart Runner from Applications to finish setup. It installs Tart,
    the GitHub CLI and jq if they're missing, and signs you in to GitHub.

    Or set up from a terminal:
      tart-runner install-deps
      tart-runner gh-login
      tart-runner init org:<your-org>
      tart-runner start
  EOS
end
