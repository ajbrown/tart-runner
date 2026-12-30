# <img src="docs/assets/app-icon.png" alt="" width="40" align="top"> tart-runner

**[Website and docs](https://ajbrown.github.io/tart-runner/)**

Runs a GitHub Actions self-hosted runner on this laptop, giving each job its own throwaway Tart VM (`ghcr.io/cirruslabs/ubuntu-runner-arm64`). Each job goes through: clone a VM, register it as an `--ephemeral` runner, run one job, delete the VM, repeat.

Three ways to control it, all backed by the same CLI:

| Front end | What |
|---|---|
| `tart-runner` CLI | `start [org]`, `stop [org]` (waits for the current job), `stop [org] --now`, `scale <org> <count>`, `status [org] [--json]`, `resources`, `stats [--json]`, `job-log <vm|org>`, `logs [n]`. Leave out the org to act on all of them. Setup: `doctor`, `install-deps`, `gh-login`, `init <targets>`, `link`, `install-rosetta`. |
| `TartRunner.app` | Menu bar panel in Bluminal Labs' style: jobs run and their hosted value, what the runners cost this Mac, and for each org an on/off switch, a runner count, its running jobs (with GitHub and live-log buttons) and Force stop; plus Start all, Stop all now, Set Up… and Open Log |
| `mcp/server.py` | MCP tools `runner_status {org}`, `runner_start {org}`, `runner_stop {org, now}`, `runner_scale {org, count}`, `runner_resources`, `runner_stats`, `runner_logs {lines}` |

Serve several orgs (or repos) at once by listing them in the config. Each one runs its own loop:

```bash
TARGETS="org:my-org org:another-org repo:me/side-project"
```

To run more than one job at a time, set how many runners (VMs) each org keeps up. Set it for every org, or override one org, where `-` and `.` in its name become `_`:

```bash
RUNNERS=1               # default for every org
RUNNERS_my_org=3        # my-org runs up to 3 jobs at once
```

Runner labels work the same way. `LABELS` (comma-separated) applies to every org, and `LABELS_<org>` overrides it for one org. New labels apply when that org restarts. A label that matches another runner pool's name lets the laptop share that pool's queue. For example, `LABELS_my_org="laptop,cybertron"` makes the laptop take `runs-on: cybertron` jobs alongside an ARC scale set named `cybertron`, and the scale set takes them all again when the laptop is off.

Or change the runner count while it runs: pick a count in the menu bar, run `tart-runner scale my-org 3`, or call the `runner_scale` MCP tool. Each one writes the config, and a running org applies the change within a few seconds. New runners start right away. Extra ones stop at once if idle, or after their current job if busy.

## Install

Requires an Apple silicon Mac with macOS 13 or later.

**With Homebrew:**

```bash
brew tap ajbrown/tap
brew trust --cask ajbrown/tap/tart-runner     # Homebrew 7+ loads third-party casks only once you trust them
brew install --cask ajbrown/tap/tart-runner
```

Then open Tart Runner from Applications and continue at step 3. The cask also puts `tart-runner` on your PATH. Update with `brew upgrade --cask tart-runner`. Uninstalling stops your runners, and `--zap` also removes settings, job history and logs.

Updating leaves your runners on and their jobs running. Runners that are already going keep the version they started with; to move them to the new one, run `tart-runner stop`, then `tart-runner start`, when it suits you.

**Updating from 0.2.2 or older** is the exception: those versions stop every runner and cancel its job when Homebrew replaces them, and nothing starts them again. Update while no job is running, then run `tart-runner start` (or switch your orgs back on in the menu bar).

**Or download it:**

1. Download `TartRunner-<version>.zip` from [Releases](https://github.com/ajbrown/tart-runner/releases), unzip it, and move **TartRunner.app** to **Applications**.
2. Open it. Releases are signed by Bluminal Labs and notarized by Apple, so it opens like any other downloaded app.
3. The **Set Up Tart Runner** window opens and walks you through the rest:
   - **Install** Tart, the GitHub CLI and jq. It uses Homebrew if you have it (it trusts only the `cirruslabs/cli/tart` formula). Otherwise it downloads the official releases into `~/.local/bin`, checks their published SHA-256 checksums, and checks that `tart.app` is signed by Cirrus Labs.
   - **Sign in** to GitHub (in Terminal, through your browser) with the `admin:org` scope, which is needed to register org runners.
   - Enter the **orgs to serve**, optionally install **Rosetta** for x86-64 jobs, and add the `tart-runner` command to your PATH.
4. Turn orgs on from the menu bar icon. The first start downloads the runner VM image (about 11 GB) and builds a base VM.

To launch the app at login, add it under System Settings → General → Login Items. You can reopen setup any time from **Set Up…** in the menu, or check from a terminal with `tart-runner doctor`.

The whole setup also works without the app:

```bash
tart-runner install-deps        # TART_RUNNER_NO_BREW=1 to skip Homebrew
tart-runner gh-login
tart-runner init org:my-org org:other-org
tart-runner start
```

### From source

```bash
./install.sh                    # builds ~/Applications/TartRunner.app, links this checkout's CLI to ~/.local/bin
scripts/build-app.sh --zip 1.2.3        # dist/TartRunner-1.2.3.zip and its .sha256
scripts/build-app.sh --notarize 1.2.3   # also notarize with Apple and staple the ticket (release builds)
```

The app icon is drawn in `menubar/icon/AppIcon.svg`. After editing it, run `swift scripts/make-icon.swift` (needs Xcode) and commit the regenerated files; the build only copies them.

`build-app.sh` signs with the first **Developer ID Application** identity in your keychain, using hardened runtime and a secure timestamp. Set `SIGN_IDENTITY` to choose one. Without an identity it signs ad-hoc, which works locally, but Gatekeeper blocks downloaded copies. `--notarize` needs a notarytool keychain profile, `tart-runner` by default (override with `NOTARY_PROFILE`). Create it once:

```bash
xcrun notarytool store-credentials tart-runner --key AuthKey_<KEYID>.p8 --key-id <KEYID> --issuer <ISSUER-ID>
```

## MCP (Orca bots / Claude Code)

```bash
claude mcp add --scope user tart-runner -- /usr/bin/python3 /Applications/TartRunner.app/Contents/Resources/mcp/server.py
```

The setup window shows this command with the right path, plus a Copy button. Any MCP client works the same way: it's a stdio server that uses only the Python standard library. From a source checkout, use `mcp/server.py` instead.

## Seeing what's running

- **Menu bar:** each busy runner shows its job name, repo and running time. Open it for the workflow and ref, its CPU, RAM and disk, **Open on GitHub** (the job's live log page), and **Show Live Log** (streams the step output from inside the VM in Terminal). A top line shows what all runners cost this Mac.
- **CLI:** `tart-runner status` lists each runner's job, link and usage (`--json` for scripts). `tart-runner resources` gives totals. `tart-runner job-log <org>` streams the running job's log (or name a VM).
- **MCP:** `runner_status` includes each job and its link, and `runner_resources` reports usage.
- **Trouble starting:** when a runner keeps failing to start (low disk, base VM build, clone, boot, registration token, or the runner can't reach GitHub), the menu bar icon turns into a warning triangle and the org shows why and for how long. `tart-runner status` prints a `! can't start` line, and `status --json` and `runner_status` include a `trouble` list.

Job details come from the runner's own output and, once per job, its job message inside the VM. CPU and memory come from each VM's macOS process, matched by its open disk image. Disk is how much each VM has grown past the shared base. CPU is ps-style, where 100 means one core.

## What you get out of it

`tart-runner stats` counts every job your Mac finishes, for today, this week (from Monday), this month and all time: jobs, passed, failed, run time, and **hosted value**, meaning what the same minutes would cost on GitHub-hosted Linux runners. GitHub bills each job per minute, rounded up, at `HOSTED_PRICE_PER_MIN` (default `$0.006`). It also shows a success-rate meter and a breakdown by org. The menu bar's **Jobs run** submenu shows the same numbers, `--json` gives them to scripts, and the MCP server's `runner_stats` tool gives them to agents. The history is kept in `~/Library/Application Support/tart-runner/jobs.jsonl`, one line per job.

## How it works

- `start` installs and loads one LaunchAgent per org (`org.tart-runner.<org>`), each running `tart-runner loop <org>`. launchd restarts a loop if it crashes. A clean drain exit stays stopped.
- All orgs clone from one shared `tart-runner-base` VM. A lock makes sure only one loop rebuilds or clones it at a time.
- **x86-64 support:** the VMs are arm64, but if Rosetta is installed on the Mac (`softwareupdate --install-rosetta`), every VM boots with Rosetta for Linux and [`vm/rosetta-setup.sh`](vm/rosetta-setup.sh) registers it in the base. amd64 binaries (for example a `linux_amd64` tool download) and `--platform linux/amd64` containers then run transparently. Rosetta doesn't support AVX instructions, so a few tools still need a real x86 runner.
- `stop` waits for a running job to finish, then exits. If the runner is idle, it stops right away. `stop --now` kills the VM, so the job in progress fails.
- When it stops, it deletes the VM and deregisters the runner from GitHub, so no offline runners pile up.
- Log: `~/Library/Logs/tart-runner.log`. State: `~/Library/Application Support/tart-runner/`.

## Preferring the laptop in workflows

GitHub has no runner priority. Instead, add a small job that checks whether a `laptop` runner is idle and picks the runner for the real jobs:

```yaml
jobs:
  pick:
    runs-on: arc-runner-set          # your always-available fallback runners
    outputs:
      runner: ${{ steps.p.outputs.runner }}
    steps:
      - id: p
        env:
          GH_TOKEN: ${{ secrets.RUNNER_READ_TOKEN }}   # needs "Self-hosted runners: read" on the org
        run: |
          idle=$(gh api orgs/${{ github.repository_owner }}/actions/runners \
            --jq '[.runners[] | select(.status=="online" and .busy==false and any(.labels[]; .name=="laptop"))] | length')
          echo "runner=$([ "$idle" -gt 0 ] && echo laptop || echo arc-runner-set)" >> "$GITHUB_OUTPUT"
  test:
    needs: pick
    runs-on: ${{ needs.pick.outputs.runner }}
    timeout-minutes: 30
```

## Limits

- Each enabled org keeps `RUNNERS` VMs up (`CPU`/`MEMORY_MB` each, even when idle), one job per VM. VMs can share CPU, but memory adds up fast, so keep the total `RUNNERS × MEMORY_MB` across enabled orgs well under your RAM.
- Closing the lid pauses the VM. A job running at that moment will probably be marked lost by GitHub.

## License

MIT. See [LICENSE](LICENSE).
