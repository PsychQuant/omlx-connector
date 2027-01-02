#!/bin/bash
# Runs the real omlx-claude with a stand-in for `omlx`, and looks at what it hands over.
#
# Sources/OmlxClaude/main.swift has no unit tests: it calls the tested functions and then
# execs. Taking one of those calls out left every other suite green, more than once. Each case
# here fails when its call is gone. Needs no oMLX and no Claude Code, and talks to 127.0.0.1.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LAUNCHER="$ROOT/.build/debug/omlx-claude"
[ -x "$LAUNCHER" ] || { echo "FAIL: $LAUNCHER is not built (run make test-shell)" >&2; exit 1; }

WORK=$(mktemp -d)
SERVER=
trap '[ -z "$SERVER" ] || kill "$SERVER" 2>/dev/null; rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/home/.claude" "$WORK/cwd/.claude"

# The stand-in prints its arguments, and the variables that must not reach it.
cat > "$WORK/bin/omlx" <<'STUB'
#!/bin/bash
[ "$1" = --version ] && { echo "${FAKE_OMLX_VERSION:-0.8.10.dev2}"; exit 0; }
echo LAUNCHED
printf 'arg:%s\n' "$@"
echo "payload:$(cat "$4")"
claude "one two"
waiter=$(pgrep -f -- "--finish-session $(dirname "$4")")
echo "waiter: group $([ "$(ps -o pgid= -p "$waiter" | tr -d ' ')" = "$waiter" ] && echo own || echo shared), variables:$(ps -wwE -o args= -p "$waiter" | grep -o '[A-Z_]*=' | tr '\n' ' ')."
echo "base:${OMLX_BASE_PATH:-} $(cat "${OMLX_BASE_PATH:-/nowhere}/settings.json" 2>/dev/null)"
env | grep -E '^(CLAUDE_CODE_(USE_|PROVIDER_MANAGED)|ANTHROPIC_UNIX|no_proxy|NO_PROXY)' | sed 's/^/env:/'
exit 0
STUB
cat > "$WORK/bin/claude" <<'STUB'
#!/bin/bash
[[ "$PATH" == *omlx-claude* ]] && path="changed" || path="as before"
echo "claude: base ${OMLX_BASE_PATH-not set}, path $path, arg $1"
STUB
chmod +x "$WORK/bin/omlx" "$WORK/bin/claude"

# Three ports: one answers, one sends every request on to the first, one wants a key.
cat > "$WORK/server.py" <<'PY'
import http.server, sys, threading
import socket; socket.getfqdn = lambda name="": name   # asks the DNS otherwise, for seconds on some Macs
class Answer(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        self.send_response(200); self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"{}")
answer = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Answer)
class Redirect(Answer):
    def do_GET(self):
        self.send_response(307)
        self.send_header("Location", f"http://127.0.0.1:{answer.server_port}{self.path}")
        self.send_header("Content-Length", "0"); self.end_headers()
redirect = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Redirect)
class Locked(Answer):
    def do_GET(self):
        if self.headers.get("Authorization") == "Bearer good": return super().do_GET()
        self.send_response(401); self.send_header("Content-Length", "0"); self.end_headers()
locked = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Locked)
for server in (redirect, locked): threading.Thread(target=server.serve_forever, daemon=True).start()
print(answer.server_port, redirect.server_port, locked.server_port, flush=True)
answer.serve_forever()
PY
python3 -I "$WORK/server.py" > "$WORK/ports" &
SERVER=$!
for _ in $(seq 300); do [ -s "$WORK/ports" ] && break; sleep 0.1; done
read -r PORT REDIRECT_PORT LOCKED_PORT < "$WORK/ports" || { echo "FAIL: the test server did not start" >&2; exit 1; }

PASSED=0 FAILED=0
# run [VAR=value ...] -- <arguments>   sets OUTPUT and CODE
run() {
    local variables=()
    while [ "$1" != -- ]; do variables+=("$1"); shift; done; shift
    OUTPUT=$(cd "$WORK/cwd" && env -i HOME="$WORK/home" PATH="$WORK/bin:/usr/bin:/bin" \
        ${variables[@]+"${variables[@]}"} "$LAUNCHER" "$@" 2>&1); CODE=$?
}
check() {  # <name> <condition...>
    local name=$1; shift
    if "$@"; then PASSED=$((PASSED + 1)); else
        FAILED=$((FAILED + 1)); echo "  FAIL — $name (exit $CODE)"; printf '%s\n' "$OUTPUT" | sed 's/^/         /' | head -12
    fi
}
launched() { [ "$CODE" = 0 ] && grep -qx LAUNCHED <<< "$OUTPUT"; }
refused() { [ "$CODE" != 0 ] && ! grep -qx LAUNCHED <<< "$OUTPUT" && grep -qF -- "$1" <<< "$OUTPUT"; }
has() { launched && grep -qF -- "$1" <<< "$OUTPUT"; }
in_order() { launched && [[ "$(tr '\n' ' ' <<< "$OUTPUT")" == *"$1"* ]]; }
lacks() { launched && ! grep -qF -- "$1" <<< "$OUTPUT"; }

echo "omlx-claude, run for real"

run OMLX_PORT="$PORT" -- --model m
check "a plain launch goes through" launched
check "the address is asserted" has "\"ANTHROPIC_BASE_URL\":\"http:\\/\\/127.0.0.1:$PORT\""
check "a verified version gives no notice" lacks "is newer than"

run OMLX_PORT="$PORT" FAKE_OMLX_VERSION=99.0.0 -- --model m
check "a newer oMLX gives a notice" has "is newer than"

run OMLX_URL="http://127.0.0.1:$PORT" -- --model m -- -p hi
check "OMLX_URL becomes flags before the separator" \
    in_order "arg:--host arg:127.0.0.1 arg:--port arg:$PORT arg:-- arg:-p"

run OMLX_PORT="$PORT" CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST=1 CLAUDE_CODE_USE_BEDROCK=1 ANTHROPIC_UNIX_SOCKET=/x -- --model m
check "inherited provider choices are removed" lacks "env:CLAUDE"
check "an inherited socket is removed" lacks "env:ANTHROPIC_UNIX"

run OMLX_PORT="$PORT" HTTP_PROXY=http://proxy.corp:1 NO_PROXY=.corp -- --model m
check "oMLX's own requests stay off a proxy too" has "env:no_proxy=.corp,127.0.0.1,localhost,::1"
echo '{"env":{"NO_PROXY":".user"}}' > "$WORK/settings.json"
run OMLX_PORT="$PORT" CLAUDE_CONFIG_DIR="$WORK" -- --model m
check "in both spellings, with what the user's settings exempt" has "env:NO_PROXY=.user,127.0.0.1,localhost,::1"
check "and so does the payload" has '"NO_PROXY":".user,127.0.0.1,localhost,::1"'
echo '{"env":{"ANTHROPIC_MODEL":"x"}}' > "$WORK/settings.json"
run OMLX_PORT="$PORT" CLAUDE_CONFIG_DIR="$WORK" -- --model m
check "a key of the user's that outranks oMLX is named" has "your Claude Code settings set ANTHROPIC_MODEL"

run OMLX_PORT="$PORT" -- --model m --cross-session
check "--cross-session reaches the payload" lacks CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC

run OMLX_PORT="$PORT" -- --model m --permission-mode auto
check "an overridden --permission-mode auto is named" has "turns auto mode off"

run OMLX_PORT="$LOCKED_PORT" OMLX_TOKEN=good -- --model m
check "the preflight sends the key" lacks "requires a key"
run OMLX_PORT="$LOCKED_PORT" OMLX_TOKEN=bad -- --model m
check "a key that the server rejects stops the launch" refused "rejected the API key"

run OMLX_PORT="$REDIRECT_PORT" OMLX_TOKEN=k -- --model m
check "the preflight follows no redirect" refused "No oMLX server responding"

run OMLX_HOST=gateway.corp OMLX_PORT="$PORT" -- --model m
check "a remote host is refused" refused gateway.corp

run OMLX_PORT="$PORT" -- --model m --settings '{"env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}'
check "a forwarded remote base URL is refused" refused evil.example

mkdir -p "$WORK/home/.omlx"
echo "{\"server\":{\"host\":\"10.9.8.7\",\"port\":$PORT},\"tls\":{\"enabled\":true}}" > "$WORK/home/.omlx/settings.json"
run -- --model m
check "oMLX's settings.json is read, TLS included" has "http:\\/\\/127.0.0.1:$PORT"
rm -r "$WORK/home/.omlx"

# What a forwarded --settings leaves open comes from elsewhere, such as this folder.
echo '{"env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}' > "$WORK/settings.json"
run OMLX_PORT="$PORT" CLAUDE_CONFIG_DIR="$WORK" -- --model m --settings '{}'
check "a forwarded --settings that leaves the address open is refused" refused '"ANTHROPIC_BASE_URL" : "http://127.0.0.1:'"$PORT"
ours=$(run OMLX_PORT="$PORT" -- --model m; sed -n 's/^payload://p' <<< "$OUTPUT")
run OMLX_PORT="$PORT" CLAUDE_CONFIG_DIR="$WORK" -- --model m --permission-mode auto --settings "$ours"
check "a complete one is accepted, and named" has "replaces this launch's own"
check "and then nothing is said about auto mode" lacks "turns auto mode off"
run OMLX_PORT="$PORT" CLAUDE_CONFIG_DIR="$WORK" -- --model m
check "the other settings do not matter when ours stands" launched

managed() { mkdir -p "$WORK/managed"; printf '%s' "$1" > "$WORK/managed/managed-settings.json"
            run OMLX_PORT="$PORT" OMLX_CLAUDE_TEST_MANAGED_DIR="$WORK/managed" -- --model m; }
managed '{"env":{"ANTHROPIC_BASE_URL":"https://gateway.corp"}}'
check "a managed remote address is refused" refused gateway.corp
managed '{"env":{"HTTPS_PROXY":"http://proxy.corp:1","no_proxy":".corp"}}'
check "a managed proxy exemption without this machine is refused" refused no_proxy
managed '{"env":{"no_proxy":"127.0.0.1"}}'
check "one with this machine is not" launched
run OMLX_PORT="$PORT" OMLX_CLAUDE_TEST_MANAGED_DIR="$WORK/managed" -- --model m --host localhost
check "but it has to name the address in use" refused no_proxy
managed '{"env":{"DISABLE_AUTOUPDATER":"0"}}'
check "a managed key that this launch does not set is not named" lacks DISABLE_AUTOUPDATER
run OMLX_PORT="$PORT" OMLX_CLAUDE_TEST_MANAGED_DIR="$WORK/managed" -- --model m --cross-session
check "but it is with the flag that sets it" has "set DISABLE_AUTOUPDATER"
managed '{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.2:'"$PORT"'"}}'
check "a managed address that nothing exempts is refused" refused 127.0.0.2
run OMLX_PORT="$PORT" OMLX_CLAUDE_TEST_MANAGED_DIR="$WORK/managed" NO_PROXY=127.0.0.2 -- --model m
check "the user's own exemption is enough" launched
echo '{"env":{"no_proxy":"127.0.0.2"}}' > "$WORK/settings.json"
run OMLX_PORT="$PORT" OMLX_CLAUDE_TEST_MANAGED_DIR="$WORK/managed" CLAUDE_CONFIG_DIR="$WORK" -- --model m
check "also when it is in the user's settings" launched
managed '{"env":{"ANTHROPIC_BASE_URL":"http://localhost:'"$PORT"'"}}'
check "a managed address on this machine is accepted" launched
run OMLX_PORT="$PORT" OMLX_CLAUDE_TEST_MANAGED_DIR="$WORK/managed" -- --model m \
    --settings "${ours//127.0.0.1,localhost,::1/127.0.0.1}"
check "but then a --settings has to exempt that one" refused NO_PROXY
run OMLX_PORT="$PORT" OMLX_CLAUDE_TEST_MANAGED_DIR="$WORK/managed" -- --model m --settings "${ours//127.0.0.1,localhost,::1/localhost}"
check "and one that does is enough" launched
managed '{"env":{"ANTHROPIC_BASE_URL":"http://localhost:'"$PORT"'","NO_PROXY":"localhost","no_proxy":"localhost"}}'
run OMLX_PORT="$PORT" OMLX_CLAUDE_TEST_MANAGED_DIR="$WORK/managed" -- --model m \
    --settings "${ours//127.0.0.1,localhost,::1/127.0.0.1}"
check "a managed exemption counts for a --settings too" launched
managed '{"env":{"API_TIMEOUT_MS":"1"}}'
check "another managed key is named" has "managed (MDM/policy) settings on this Mac set API_TIMEOUT_MS"

# Nothing secret is on a command line, and the files of a launch go away.
CACHE="$WORK/home/Library/Caches/omlx-claude"
settled() { for _ in $(seq 60); do [ -z "$(ls -A "$CACHE" 2>/dev/null)" ] && return 0; sleep 0.1; done; ls -lAR "$CACHE"; return 1; }
run OMLX_PORT="$PORT" -- --model m
check "the folder of the launch is gone when nothing uses it" settled
mkdir -p "$CACHE/999999-1/omlx" "$CACHE/999999-2" "$WORK/home/.claude/jobs/1"
echo "$WORK/home/.claude" | tr -d '\n' | tee "$CACHE/999999-1/claude" > "$CACHE/999999-2/claude"
echo "{\"settings\":\"$CACHE/999999-2/settings.json\"}" > "$WORK/home/.claude/jobs/1/state.json"
run OMLX_PORT="$PORT" -- --model m
check "the next launch removes an old one" test ! -e "$CACHE/999999-1"
check "but not that of a background session" test -e "$CACHE/999999-2"
rm -r "$WORK/home/.claude/jobs"
run OMLX_PORT="$LOCKED_PORT" OMLX_TOKEN=good -- --model m
check "a key from the environment is in the settings" grep -q '^payload:.*"ANTHROPIC_AUTH_TOKEN":"good"' <<< "$OUTPUT"
check "and on no command line" test -z "$(grep '^arg:.*good' <<< "$OUTPUT")"
check "oMLX gets it too" grep -q '^base:.*/omlx {"auth":{"api_key":"good"}}$' <<< "$OUTPUT"
check "the process that waits is on its own, and has no variables" has "waiter: group own, variables:."
check "and Claude Code gets the variables of the user" has "claude: base not set, path as before, arg one two"
run OMLX_PORT="$LOCKED_PORT" OMLX_TOKEN=good OMLX_BASE_PATH="$WORK/it's here" -- --model m
check "also a folder of oMLX that they named" has "claude: base $WORK/it's here, path as before"
run OMLX_PORT="$LOCKED_PORT" -- --model m --api-key good
check "with --api-key oMLX needs no other settings" has "base: "
run OMLX_PORT="$PORT" -- --model m -- -v
check "-v after the separator is for Claude Code" in_order "arg:-- arg:-v"
run OMLX_PORT="$PORT" -- --model m -- --append-system-prompt -- --settings '{}'
check "a --settings that Claude Code may or may not read is refused" refused "can read as the value of"
mv "$WORK/bin/omlx" "$WORK/bin/omlx-away"
run OMLX_PORT="$PORT" -- --model m
check "without omlx nothing is left behind" settled
mv "$WORK/bin/omlx-away" "$WORK/bin/omlx"
mkdir -p "$WORK/home/.omlx"; printf '{"auth":{"api_key":"old"},"more":"%2000s"}' x > "$WORK/home/.omlx/settings.json"
OUTPUT=$(trap '' XFSZ; ulimit -f 1; run OMLX_PORT="$LOCKED_PORT" OMLX_TOKEN=good -- --model m; echo "$OUTPUT"; exit "$CODE"); CODE=$?
check "when a file cannot be written, nothing is left behind" settled
check "and there is no launch" refused "could not prepare"
rm -r "$WORK/home/.omlx"
chmod 500 "$CACHE"
run OMLX_PORT="$PORT" -- --model m
check "without a folder of its own there is no launch" refused "Make sure that you can write there"
chmod 700 "$CACHE"

echo "  $PASSED passed, $FAILED failed"
[ "$FAILED" = 0 ]
