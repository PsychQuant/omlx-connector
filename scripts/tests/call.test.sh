#!/bin/bash
# `OmlxConnectorMCP --call`: one tool call without a client. Runs the built program against a
# stand-in for oMLX on a free port.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROGRAM="$ROOT/.build/debug/OmlxConnectorMCP"
WORK=$(mktemp -d)
SERVER=""
trap '[ -z "$SERVER" ] || kill "$SERVER" 2> /dev/null; rm -rf "$WORK"' EXIT
mkdir "$WORK/home"
cat > "$WORK/omlx.py" <<'STUB'
import http.server, json, sys
import socket; socket.getfqdn = lambda name="": name   # asks the DNS otherwise, for seconds on some Macs
class Handler(http.server.BaseHTTPRequestHandler):
    def answer(self, body):
        data = json.dumps(body).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def do_GET(self):
        self.answer({"models": [{"id": "m", "loaded": True, "model_type": "llm"}]})
    def do_POST(self):
        prompt = json.loads(self.rfile.read(int(self.headers["Content-Length"])))["messages"][-1]["content"]
        self.answer({"model": "m", "choices": [{"message": {"content": "heard: " + prompt}, "finish_reason": "stop"}]})
    def log_message(self, *_): pass
server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
STUB
python3 -I "$WORK/omlx.py" > "$WORK/port" & SERVER=$!
for _ in $(seq 600); do [ -s "$WORK/port" ] && break; sleep 0.05; done

PASSED=0 FAILED=0
# expect <name> <exit status> <text in the output> <input> [arguments...]
expect() {
    local name=$1 wanted=$2 text=$3 input=$4; shift 4
    local output status
    output=$(printf '%s' "$input" | env -i HOME="$WORK/home" OMLX_BASE_PATH="$WORK/home" \
        OMLX_BASE_URL="http://127.0.0.1:$(cat "$WORK/port")" "$PROGRAM" "$@" 2>&1); status=$?
    if [ "$status" = "$wanted" ] && [[ "$output" == *"$text"* ]]; then PASSED=$((PASSED + 1)); else
        FAILED=$((FAILED + 1)); echo "  FAIL — $name (exit $status): $output"; fi
}

echo "--call"
# spectra-scenario: server-command-line / A tool is called by hand / what is printed
expect "a tool without arguments"            0 '"count" : 1'         ""                --call local_models
expect "a tool with arguments"               0 '"text" : "heard: hi"' ""               --call local_complete '{"prompt":"hi"}'
expect "arguments from the input"            0 '"text" : "heard: yo"' '{"prompt":"yo"}' --call local_complete -
expect "an option inside the arguments"      0 '"text" : "heard: -v"' ""               --call local_complete '{"prompt":"-v"}'
expect "an unknown tool"                     1 "Unknown tool: nope"   ""                --call nope
expect "a missing parameter"                 1 "prompt is required"   ""                --call local_complete
expect "no name"                             2 "takes the name"       ""                --call
expect "not an object"                       2 "not a JSON object"    ""                --call local_complete '[1]'
expect "too many arguments"                  2 "takes the name"       ""                --call local_complete '{}' '{}'
expect "-v after --call is not an option"    1 "Unknown tool: -v"     ""                --call -v

echo "  $PASSED passed, $FAILED failed"
[ "$FAILED" = 0 ] && [ "$PASSED" = 10 ]
