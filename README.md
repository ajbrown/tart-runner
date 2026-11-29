# tart-runner

Runs a GitHub Actions self-hosted runner on this laptop, giving each job its own throwaway Tart VM (`ghcr.io/cirruslabs/ubuntu-runner-arm64`). Each job goes through: clone a VM, register it as an `--ephemeral` runner, run one job, delete the VM, repeat.

Three ways to control it, all backed by the same CLI:

| Front end | What |
|---|---|
| `tart-runner` CLI | `start [org]`, `stop [org]` (waits for the current job), `stop [org] --now`, `scale <org> <count>`, `status [org] [--json]`, `logs [n]`. Leave out the org to act on all of them. |
| `TartRunner.app` | Menu bar icon: for each org, an on/off toggle with its state, a Runners picker (1–6) and Force stop; plus Stop all now and Open Log |
| `mcp/server.py` | MCP tools `runner_status {org}`, `runner_start {org}`, `runner_stop {org, now}`, `runner_scale {org, count}`, `runner_logs {lines}` |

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

```bash
./install.sh                       # links CLI to ~/.local/bin, builds ~/Applications/TartRunner.app
$EDITOR ~/.config/tart-runner/config
open ~/Applications/TartRunner.app
```

Requires `tart`, `gh` (logged in with `admin:org` for org runners, or `repo` for repo runners), `jq` and Xcode command line tools. The first start pulls the image if it isn't cached locally (several GB).

To launch the menu bar app at login, add it under System Settings → General → Login Items.

## MCP (Orca bots / Claude Code)

```bash
claude mcp add --scope user tart-runner -- /usr/bin/python3 /path/to/tart-runner/mcp/server.py
```

Any MCP client works the same way: it's a stdio server that uses only the Python standard library.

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
