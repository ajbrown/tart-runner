#!/bin/bash
# Checks the CLI's config editing and stats math against a throwaway home. No VMs, no GitHub.
# Run: bash tests/cli.sh
set -uo pipefail
CLI="$(cd "$(dirname "$0")/.." && pwd)/bin/tart-runner"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T" TART_RUNNER_CONFIG="$T/config"
mkdir -p "$T/.local/bin"   # the CLI puts ~/.local/bin first on PATH; stub the tools it checks for
printf '#!/bin/sh\nexit 0\n' > "$T/.local/bin/tart"
printf '#!/bin/sh\nexit 1\n' > "$T/.local/bin/gh"
chmod +x "$T/.local/bin/tart" "$T/.local/bin/gh"

fails=0
check() { # <name> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected [$2], got [$3]"; fails=$((fails + 1)); fi
}
conf() { env -i /bin/bash -c '. "$1" && eval "echo \"\$$2\""' _ "$TART_RUNNER_CONFIG" "$1"; }

# init rewrites a multi-org TARGETS line and keeps the rest of the file loadable
cat > "$TART_RUNNER_CONFIG" <<'EOF'
TARGETS="org:one org:two"   # orgs to serve
RUNNERS_two=2
EOF
"$CLI" init org:acme org:widgets >/dev/null
check "init sets TARGETS" "org:acme org:widgets" "$(conf TARGETS)"
check "init keeps later settings" "2" "$(conf RUNNERS_two)"

# scale adds a missing count, then updates it in place
"$CLI" scale acme 3 >/dev/null
check "scale adds a count" "3" "$(conf RUNNERS_acme)"
"$CLI" scale acme 5 >/dev/null
check "scale updates a count" "5" "$(conf RUNNERS_acme)"
check "scale writes one line" "1" "$(grep -c '^RUNNERS_acme=' "$TART_RUNNER_CONFIG")"
"$CLI" scale acme 0 >/dev/null 2>&1
check "scale rejects 0" "5" "$(conf RUNNERS_acme)"

# stats: hosted value bills each job by the minute, rounded up
H="$T/Library/Application Support/tart-runner"; mkdir -p "$H"
now=$(date +%s)
cat > "$H/jobs.jsonl" <<EOF
{"end":$now,"start":$((now - 30)),"secs":30,"result":"succeeded","org":"acme"}
{"end":$now,"start":$((now - 61)),"secs":61,"result":"failed","org":"acme"}
{"end":$now,"start":$((now - 5)),"secs":5,"result":"canceled","org":"widgets"}
{"end":1577880000,"start":1577879880,"secs":120,"result":"succeeded","org":"widgets"}
EOF
s=$("$CLI" stats --json)
check "stats today jobs" "3 1 1 1" "$(jq -r '.today | "\(.jobs) \(.passed) \(.failed) \(.other)"' <<<"$s")"
check "stats today billed minutes" "4" "$(jq -r .today.billed_min <<<"$s")"     # 1 + 2 + 1
check "stats today value" "0.02" "$(jq -r .today.value <<<"$s")"                # 4 x \$0.006, to the cent
check "stats all time" "4 6 0.04" "$(jq -r '.all | "\(.jobs) \(.billed_min) \(.value)"' <<<"$s")"
check "stats by org" "acme 2,widgets 2" "$(jq -r '[.by_org[] | "\(.org) \(.jobs)"] | sort | join(",")' <<<"$s")"

# the MCP server refuses org names the CLI would read as flags
mcp=$(/usr/bin/python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import server; print(server.call_tool("runner_stop", {"org": "--now"})[1])' "$(dirname "$CLI")/../mcp")
check "mcp rejects --now as an org" "True" "$mcp"

# trouble: a worker that can't start is reported; one whose runner is online again is not
eval "$(sed -n '/^trouble_json()/,/^}/p' "$CLI")"
TSTATE="$T/trouble"; mkdir -p "$TSTATE"
printf '100\tonly 20 GB disk free, needs 30\n' > "$TSTATE/trouble.1"
printf '200\tVM did not boot\n' > "$TSTATE/trouble.2"; echo laptop-x-2-1 > "$TSTATE/vm.2"
printf 'junk\n' > "$TSTATE/trouble.3"
tj=$(trouble_json '[{"vm":"laptop-x-2-1","state":"idle"}]')
check "trouble reports a stuck worker" '[{"runner":1,"since":100,"reason":"only 20 GB disk free, needs 30"}]' "$tj"
tj=$(trouble_json '[{"vm":"laptop-x-2-1","state":"starting"}]')
check "trouble keeps a runner not yet online" "1 2" "$(jq -r 'map(.runner) | join(" ")' <<<"$tj")"

# a typo'd org name never reaches the config
"$CLI" init org:acme. >/dev/null 2>&1
check "init rejects org:acme." "org:acme org:widgets" "$(conf TARGETS)"

# a broken config: the CLI says so, and a running loop keeps its runner count instead of dropping to 1
cp "$TART_RUNNER_CONFIG" "$T/good"
printf 'TARGETS="org:acme" org:widgets"\nRUNNERS_acme=5\n' > "$TART_RUNNER_CONFIG"
out=$("$CLI" status 2>&1); rc=$?
check "broken config exits 2" "2" "$rc"
check "broken config is named" "1" "$(grep -c 'has a syntax error, fix it first' <<<"$out")"
eval "$(sed -n '/^desired_count()/,/^}/p' "$CLI")"
CONF="$TART_RUNNER_CONFIG" SLUG=acme COUNT=4
check "broken config keeps the count" "4" "$(desired_count)"
cp "$T/good" "$TART_RUNNER_CONFIG"
check "good config sets the count" "5" "$(desired_count)"

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
