#!/bin/bash
# Repeats, with the installed Claude Code and oMLX, what omlx-claude relies on and nobody
# documents (#63, #12). Run it before a release, and when Claude Code is newer than
# `lastVerifiedClaudeCodeVersion`. About a minute.
#
# The server, the home folder, the keys and the keychain are stand-ins: no model, no account.
# Not covered: managed settings, which only root can install.

set -uo pipefail
unset CDPATH OMLX_TOKEN OMLX_API_KEY
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BINARY="$REPO/.build/debug/omlx-claude"
VERIFIED=$(sed -n 's/.*lastVerifiedClaudeCodeVersion = "\(.*\)".*/\1/p' "$REPO/Sources/OmlxConnectorCore/UpstreamWorkaround.swift")

echo "headed/claude-code"
CLAUDE=$(command -v claude) OMLX=$(command -v omlx)
for need in "$CLAUDE" "$OMLX" "$(command -v tmux)" "$BINARY"; do
    [ -x "$need" ] && continue
    echo "  SKIP — needs claude, omlx, tmux and a debug build"; [ "${REQUIRE_FULL_SUITE:-}" != 1 ]; exit
done

WORK=$(cd "$(mktemp -d)" && pwd -P)
TMUX_ARGS=(tmux -L "omlx-connector-$$")
PIDS=()
finish() { "${TMUX_ARGS[@]}" kill-server 2>/dev/null; [ ${#PIDS[@]} = 0 ] || kill "${PIDS[@]}" 2>/dev/null; pkill -f "$WORK" 2>/dev/null; rm -rf "$WORK"; }
trap finish EXIT
H="$WORK/home" CACHE="$WORK/home/Library/Caches/omlx-claude" KEY=made-up-key
mkdir -p "$H/.claude" "$WORK/bin" "$WORK/project"
printf '#!/bin/sh\nfor a; do [ "$last" = -s ] && echo "$a" >> "%s/keychain"; last=$a; done\nexit 44\n' "$WORK" > "$WORK/bin/security"
chmod +x "$WORK/bin/security"
ln -s "$CLAUDE" "$WORK/bin/claude"; ln -s "$OMLX" "$WORK/bin/omlx"
serve() { python3 -I "$REPO/scripts/tests/stubs/fake-claude-server.py" "$WORK/$1.log" ${2:-} > "$WORK/$1.port" & PIDS+=($!); }
serve ours "$KEY"; serve other
for _ in $(seq 50); do [ -s "$WORK/ours.port" ] && [ -s "$WORK/other.port" ] && break; sleep 0.1; done
PORT=$(cat "$WORK/ours.port") OTHER=http://127.0.0.1:$(cat "$WORK/other.port")
# Like the settings of a gateway: what #2715 is about. A session that follows them reaches the other server.
MINE='{"model":"opus","env":{"ANTHROPIC_BASE_URL":"'$OTHER'","ANTHROPIC_AUTH_TOKEN":"other"}}'
STATE='{"hasCompletedOnboarding":true,"theme":"dark","projects":{"'$WORK/project'":{"hasTrustDialogAccepted":true}}}'
reset() { printf '%s' "$MINE" > "$H/.claude/settings.json"; printf '%s' "$STATE" > "$H/.claude.json"; : > "$WORK/ours.log"; : > "$WORK/other.log"; : > "$WORK/keychain"; }
CLEAN=(env -i HOME="$H" USER=nobody TERM=xterm-256color PATH="$WORK/bin:/opt/homebrew/bin:/usr/bin:/bin")

PASSED=0 FAILED=0
check() {  # check <what> <command…>
    local name=$1; shift
    if "$@"; then PASSED=$((PASSED + 1)); echo "  ok   — $name"; else
        FAILED=$((FAILED + 1)); echo "  FAIL — $name"; printf '%s\n' "${OUTPUT:-}" | tail -12 | sed 's/^/         /'; fi
}
asked() { grep -q "POST /v1/messages.* 200" "$WORK/$1.log"; }
only() { asked "$1" && ! asked "$2"; }
model() { /usr/bin/jq -r .model "$H/.claude/settings.json"; }
settled() { for _ in $(seq 60); do [ -z "$(ls -A "$CACHE" 2>/dev/null)" ] && return 0; sleep 0.1; done; return 1; }
launch() { OUTPUT=$(cd "$WORK/project" && timeout 60 "${CLEAN[@]}" OMLX_PORT="$PORT" OMLX_TOKEN=$KEY "$BINARY" "$@" < /dev/null 2>&1); }
direct() { OUTPUT=$(cd "$WORK/project" && timeout 60 "${CLEAN[@]}" "$CLAUDE" -p hi --model m "$@" < /dev/null 2>&1); }

echo " one session with -p"
reset; launch -p "first"
check "the session goes to the address of this launch, not to the one in the user's settings" only ours other
check "oMLX gives its key to every request, without --model" test -z "$(grep 401 "$WORK/ours.log")"
check "the folder of the session is gone" settled

echo " which settings Claude Code reads"
ours='{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:'$PORT'","ANTHROPIC_AUTH_TOKEN":"'$KEY'"}}'
reset; direct --settings "$ours"
check "--settings wins over the user's settings" only ours other
reset; direct --settings "$ours" --settings '{}'
check "only the last --settings counts" only other ours
reset; direct --settings "${ours%\}},\"cleanupPeriodDays\":\"30\"}"
check "one value of the wrong type next to env makes it skip all of them" only other ours
reset; direct --settings "${ours%\}\}},\"ANTHROPIC_UNIX_SOCKET\":\"$WORK/none\"}}"
check "ANTHROPIC_UNIX_SOCKET has no effect in settings" only ours other

echo " an interactive session"
screen() { "${TMUX_ARGS[@]}" capture-pane -p 2>/dev/null; }
see() { for _ in $(seq 80); do OUTPUT=$(screen); grep -qE "$1" <<< "$OUTPUT" && return 0; sleep 0.25; done; return 1; }
typed() { "${TMUX_ARGS[@]}" send-keys -l "$1"; sleep 1; "${TMUX_ARGS[@]}" send-keys Enter; }
reset
"${TMUX_ARGS[@]}" new-session -d -x 140 -y 45 -c "$WORK/project" \
    "${CLEAN[@]}" OMLX_PORT="$PORT" OMLX_TOKEN=$KEY "$BINARY"
check "it starts in manual mode" see "manual mode on"
typed "/model sonnet"; check "/model changes the model" see "(Set|Kept) model"
check "and writes to the user's own settings, as the README says (#12)" test "$(model)" = sonnet
check "no command line has the key" test -z "$(ps -axww -o args= | grep "$KEY" | grep -vE "grep|env -i|fake-claude-server|tmux")"
"${TMUX_ARGS[@]}" send-keys C-c; sleep 0.3; "${TMUX_ARGS[@]}" send-keys C-c
check "the folder of the session is gone" settled

echo " a background session"
state() { OUTPUT=$(cd "$WORK/project" && "${CLEAN[@]}" "$CLAUDE" agents --json --all 2>&1); }
reset; launch --bg "hello"
check "it starts" grep -q backgrounded <<< "$OUTPUT"
JOB=$(sed -n 's/.*backgrounded · \([0-9a-f]*\).*/\1/p' <<< "$OUTPUT" | head -1)
for _ in $(seq 80); do asked ours && break; sleep 0.25; done
check "it reaches the address of this launch" only ours other
sleep 1; check "and its settings stay" test -n "$(ls "$CACHE"/*/settings.json 2>/dev/null)"
launch -p "another"; check "also at the next launch" test -n "$(ls "$CACHE"/*/settings.json 2>/dev/null)"
OUTPUT=$("${CLEAN[@]}" "$CLAUDE" stop "$JOB" 2>&1; "${CLEAN[@]}" "$CLAUDE" rm "$JOB" 2>&1; "${CLEAN[@]}" "$CLAUDE" daemon stop --any 2>&1; grep -rl "$CACHE" "$H/.claude" 2>/dev/null)
launch -p "the last"
check "until the session is deleted" settled

echo "  $PASSED passed, $FAILED failed"
INSTALLED=$("$CLAUDE" --version | awk '{print $1}')
[ "$FAILED" = 0 ] || { echo "  Claude Code $INSTALLED, last verified $VERIFIED"; exit 1; }
[ "$INSTALLED" = "$VERIFIED" ] \
    || echo "  Claude Code is $INSTALLED now: set lastVerifiedClaudeCodeVersion to it (was $VERIFIED)"
