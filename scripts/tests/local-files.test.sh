#!/bin/bash
# The hook that asks before Claude reads a file that a local tool got by its path. Runs the real
# hook with the input that Claude Code gives it. No Claude Code, no model.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
echo "the hook for files of the local tools"
if [ ! -x /usr/bin/jq ]; then echo "  this macOS has no jq: the hook does nothing"; exit 0; fi
WORK=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home" "$WORK/a b/sub"
echo secret > "$WORK/a b/talk.txt"; echo else > "$WORK/a b/other.txt"; ln -s "$WORK/a b/talk.txt" "$WORK/link.txt"

# hook <event> <tool> <tool input as JSON> [session]
hook() {
    /usr/bin/jq -n --arg e "$1" --arg t "$2" --argjson i "$3" --arg s "${4:-one}" --arg c "$WORK/a b" \
        '{hook_event_name: $e, tool_name: $t, tool_input: $i, session_id: $s, cwd: $c, tool_response: null}' \
        | env -i HOME="$WORK/home" PATH=/usr/bin:/bin CLAUDE_PLUGIN_DATA="$WORK/data" bash "$ROOT/plugin/hooks/local-files.sh" 2>&1
}
PASSED=0 FAILED=0
# expect <asks|nothing> <name> <hook arguments...>
expect() {
    local wanted=$1 name=$2 output got=nothing; shift 2
    output=$(hook "$@")
    [ -z "$output" ] || got=$(/usr/bin/jq -r '.hookSpecificOutput | select(.hookEventName == "PreToolUse") | .permissionDecision + "s"' <<< "$output" 2>&1)
    if [ "$got" = "$wanted" ]; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); echo "  FAIL — $name: $output"; fi
}
path() { /usr/bin/jq -n --arg p "$1" --arg k "${2:-file_path}" '{($k): $p}'; }
run() { /usr/bin/jq -n --arg c "$1" '{command: $c}'; }
TOOL=mcp__plugin_omlx-connector_omlx__local_summarize

expect nothing "nothing was given to a local tool" PreToolUse Read "$(path "$WORK/a b/talk.txt")"
expect nothing "text in a call is not a file" PreToolUse $TOOL '{"text":"\"output_path\""}'
[ ! -e "$WORK/data" ] && PASSED=$((PASSED + 1)) || { FAILED=$((FAILED + 1)); echo "  FAIL — and nothing is written"; }
# spectra-scenario: file-delegation / Claude is about to read a file of a local tool / the input and the output
expect nothing "the call itself may go on" PreToolUse $TOOL '{"input_path":"talk.txt","output_path":"sub/new.txt"}'
expect asks "the input"                          PreToolUse Read "$(path "$WORK/a b/talk.txt")"
expect asks "the output, before it is there"     PreToolUse Read "$(path "$WORK/a b/sub/new.txt")"
echo result > "$WORK/a b/sub/new.txt"
expect asks "and afterwards"                     PreToolUse Edit "$(path "$WORK/a b/sub/new.txt")"
expect asks "by a link"                          PreToolUse Read "$(path "$WORK/link.txt")"
expect asks "by another spelling"                PreToolUse Read "$(path "$WORK/a b/sub/../TALK.txt")"
expect asks "a search in the folder"             PreToolUse Grep '{"pattern":"s","output_mode":"content"}'
expect asks "a search in the file"               PreToolUse Grep "$(path "$WORK/link.txt" path | /usr/bin/jq '. + {output_mode: "content"}')"
expect nothing "a search that shows names only"  PreToolUse Grep '{"pattern":"s"}'
expect asks "a command that reads it"            PreToolUse Bash "$(run "cd sub; cat ../talk.txt")"
expect nothing "a command that does not"         PreToolUse Bash "$(run "ls -l talk.txt && open talk.txt")"
expect nothing "another file"                    PreToolUse Read "$(path "$WORK/a b/other.txt")"
expect nothing "another session"                 PreToolUse Read "$(path "$WORK/a b/talk.txt")" two
# spectra-scenario: file-delegation / The user allows it / one of two files
expect nothing "after the user allowed the input" PostToolUse Read "$(path "$WORK/a b/talk.txt")"
expect nothing "it is not asked again"           PreToolUse Read "$(path "$WORK/a b/talk.txt")"
expect asks "but for the output"                 PreToolUse Read "$(path "$WORK/a b/sub/new.txt")"
expect nothing "a session name is no path"       PreToolUse $TOOL '{"input_path":"talk.txt","output_path":"x"}' ../../out
if [ -z "$(find "$WORK/data" -type f -perm +077; find "$WORK/data/local-files" -perm +077)" ] && [ ! -e "$WORK/out" ]; then PASSED=$((PASSED + 1)); else
    FAILED=$((FAILED + 1)); echo "  FAIL — only the user can read the list"; fi

echo "  $PASSED passed, $FAILED failed"
[ "$FAILED" = 0 ] && [ "$PASSED" = 21 ]
