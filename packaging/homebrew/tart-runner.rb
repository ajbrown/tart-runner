cask "tart-runner" do
  version "0.1.1"
  sha256 "6bfcd804afb3523ffa113141129ad09778435f07f88c91d58ab4eadae51d6e18"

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

  # Stop runners first, so their VMs are deleted and their GitHub registrations removed.
  uninstall early_script: {
              executable:   "#{appdir}/TartRunner.app/Contents/Resources/bin/tart-runner",
              args:         ["stop", "--now"],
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
