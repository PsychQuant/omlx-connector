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
env | grep -E '^CLAUDE_CODE_(USE_|PROVIDER_MANAGED)' | sed 's/^/env:/'
exit 0
STUB
chmod +x "$WORK/bin/omlx"

# Two ports: one answers, the other sends every request on to the first.
cat > "$WORK/server.py" <<'PY'
import http.server, sys, threading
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
threading.Thread(target=redirect.serve_forever, daemon=True).start()
print(answer.server_port, redirect.server_port, flush=True)
answer.serve_forever()
PY
python3 -I "$WORK/server.py" > "$WORK/ports" &
SERVER=$!
for _ in $(seq 50); do [ -s "$WORK/ports" ] && break; sleep 0.1; done
read -r PORT REDIRECT_PORT < "$WORK/ports" || { echo "FAIL: the test server did not start" >&2; exit 1; }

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

run OMLX_PORT="$PORT" CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST=1 CLAUDE_CODE_USE_BEDROCK=1 -- --model m
check "inherited provider choices are removed" lacks "env:"

run OMLX_PORT="$PORT" -- --model m --cross-session
check "--cross-session reaches the payload" lacks CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC

run OMLX_PORT="$PORT" -- --model m --permission-mode auto
check "an overridden --permission-mode auto is named" has "turns auto mode off"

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

echo '{"x":"\ud800","env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}' > "$WORK/cwd/.claude/settings.local.json"
run OMLX_PORT="$PORT" -- --model m --settings '{}'
check "a fallback file that cannot be read is refused" refused settings.local.json
run OMLX_PORT="$PORT" -- --model m
check "the same file does not matter when ours stands" launched

echo "  $PASSED passed, $FAILED failed"
[ "$FAILED" = 0 ]
