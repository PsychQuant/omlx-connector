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
expect nothing "a search in other files"         PreToolUse Grep '{"pattern":"s","output_mode":"content","glob":"*.swift"}'
expect asks "a search in all but one"            PreToolUse Grep '{"pattern":"s","output_mode":"content","glob":"!*.swift"}'
expect asks "a search in two kinds"              PreToolUse Grep '{"pattern":"s","output_mode":"content","glob":"*.swift *.txt"}'
expect asks "a pattern with braces"              PreToolUse Grep '{"pattern":"s","output_mode":"content","glob":"*.{swift,txt}"}'
expect nothing "a search that the user allowed"  PostToolUse Grep '{"pattern":"s","output_mode":"content"}'
expect asks "forgets nothing"                    PreToolUse Read "$(path "$WORK/a b/talk.txt")"
expect nothing "a search that shows names only"  PreToolUse Grep '{"pattern":"s"}'
# What counts as showing a file, and what does not.
for command in "cd sub; cat ../talk.txt" "cat TALK.txt" "cat ta'lk'.txt" "head -3 ../link.txt" "cat t*.txt" "cat t*" "sed -n 1,5p talk.txt | wc" \
    "ls && LC_ALL=C /usr/bin/tail talk.txt" "wc < talk.txt" "iconv -f big5 talk.txt" "git show HEAD:talk.txt" "find . -exec cat talk.txt" \
    "python3 -c \"import os; print(open('talk.txt').read())\"" $'python3 - <<X\nprint(open("talk.txt").read())\nX' \
    "grep -rn secret ." "grep -rn secret" "rg secret" "rg secret -g '*.txt'" "grep -r --include='*.txt' s ." "git grep secret" 'x=$(cat talk.txt)' \
    "grep -rn -C 3 secret ." "rg -C 3 secret" "rg -tcpp secret" "grep -E 'a|b' talk.txt" "awk '{print; x}' talk.txt" "sed -n '1p;2p' talk.txt" \
    "grep -rl x $WORK/home; rg secret" "rg x -g '*.swift'; rg secret" "rg x -g '!talk.txt' -g '!new.txt' && rg secret" "rg s -g '*.{txt,md}'" \
    "bash -c 'cd sub; cat ../talk.txt'" "jq '.a | .b' talk.txt" \
    $'# let\'s look\ncat talk.txt' $'x=1  # don\'t\ncd sub; cat ../talk.txt' 'echo "$(cd sub && cat ../talk.txt)"' 'echo "`ls; cat talk.txt`"' \
    $'ls # x\\\ncat talk.txt' $'echo a\\\\\ncat talk.txt' "rg error-grid" "rg -L secret" "rg -rl secret" 'echo "$(grep -E '"'a|b'"' talk.txt)"' $'cat \\\n  talk.txt <<E\nit\'s\nE' \
    $'cat > x <<E\n# it\'s; don\'t\nE\ncd sub; cat ../talk.txt' $'cat > x <<E\nit\'s\nE\ncat talk.txt; echo \'a\''  $'cat > x <<E\nit\'s\nE\ncat talk.txt'; do
    expect asks "$command" PreToolUse Bash "$(run "$command")"
done
for command in "ls -l talk.txt && open talk.txt" "cat o*.txt" "ls -l talk.txt | head -1" "rm talk.txt; python3 build.py" "cat my-talk.txt" \
    "git commit -m 'cut talk.txt from the list'" "cat talk.txt.md" "grep -rl secret ." "grep -r --include='*.swift' s ." "rg x -g '!talk.txt' -g '!new.txt'" \
    "grep -rn x $WORK/home" "node build.js --outdir talk" "mv talk.txt talk.txt" \
    "grep -rlE 's|t' ." "echo 'cat talk.txt'" "ls # cat talk.txt" 'echo "a; cat talk.txt"'  "grep -E 'a|b' other.txt && ls talk.txt"; do
    expect nothing "$command" PreToolUse Bash "$(run "$command")"
done
for call in 'Grep {"pattern":"s","output_mode":"content"}' "Bash $(run "cat talk.txt sub/new.txt" | /usr/bin/jq -c .)"; do
    both=$(hook PreToolUse "${call%% *}" "${call#* }")
    if [[ "$both" == *"/talk.txt, "*"/new.txt"* || "$both" == *"/new.txt, "*"/talk.txt"* ]]; then PASSED=$((PASSED + 1)); else
        FAILED=$((FAILED + 1)); echo "  FAIL — the question names every file: $both"; fi
done
expect nothing "another file"                    PreToolUse Read "$(path "$WORK/a b/other.txt")"
expect nothing "another session"                 PreToolUse Read "$(path "$WORK/a b/talk.txt")" two
# spectra-scenario: file-delegation / The user allows it / one of two files
expect nothing "after the user allowed the input" PostToolUse Read "$(path "$WORK/a b/talk.txt")"
expect nothing "it is not asked again"           PreToolUse Read "$(path "$WORK/a b/talk.txt")"
expect asks "but for the output"                 PreToolUse Read "$(path "$WORK/a b/sub/new.txt")"
# Calls at the same time: none of the paths may get lost.
for i in $(seq 20); do echo x > "$WORK/a b/$i.in"; hook PreToolUse $TOOL "{\"input_path\":\"$i.in\",\"output_path\":\"$i.out\"}" many & done; wait
for i in $(seq 10); do hook PostToolUse Read "$(path "$WORK/a b/$i.in")" many & done; wait
left=$(ls "$WORK/data/local-files/many" | wc -l)
if [ "$left" -eq 30 ]; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); echo "  FAIL — $left of 30 paths are left"; fi
# Names that need care, and the home folder.
for name in "my talk.txt" "it's.txt" $'two\nlines.txt' "-x.txt" "[a].txt" "café.txt"; do
    echo x > "$WORK/home/$name"
    hook PreToolUse $TOOL "$(/usr/bin/jq -n --arg p "~/$name" '{input_path: $p, output_path: "~/r.txt"}')" names
    expect asks "Read of $name" PreToolUse Read "$(path "$WORK/home/$name")" names
done
expect asks "a space in a command"  PreToolUse Bash "$(run 'cat ~/my\ talk.txt')" names
expect asks "an accent in another form" PreToolUse Bash "$(run "cat ~/$(printf 'cafe\xcc\x81.txt')")" names
for i in $(seq 100); do cp "$WORK/data/local-files/names"/* "$WORK/data/local-files/many/" 2>/dev/null; cp "$(ls -d "$WORK/data/local-files/many"/* | head -1)" "$WORK/data/local-files/many/copy$i"; done
SECONDS=0; for i in 1 2 3 4 5; do hook PreToolUse Read "$(path "$WORK/a b/other.txt")" many > /dev/null; done
if [ "$SECONDS" -le 3 ]; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); echo "  FAIL — five calls with 130 paths took $SECONDS seconds"; fi
mkdir "$WORK/data/local-files/old"; touch -t 202001010000 "$WORK/data/local-files/old"
hook PreToolUse $TOOL '{"input_path":"talk.txt","output_path":"x"}' new
if [ ! -e "$WORK/data/local-files/old" ]; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); echo "  FAIL — an old session is still there"; fi
expect nothing "a session name is no path"       PreToolUse $TOOL '{"input_path":"talk.txt","output_path":"x"}' ../../out
if [ -z "$(find "$WORK/data" -type f -perm +077; find "$WORK/data/local-files" -perm +077)" ] && [ ! -e "$WORK/out" ]; then PASSED=$((PASSED + 1)); else
    FAILED=$((FAILED + 1)); echo "  FAIL — only the user can read the list"; fi

echo "  $PASSED passed, $FAILED failed"
[ "$FAILED" = 0 ] && [ "$PASSED" = 103 ]
