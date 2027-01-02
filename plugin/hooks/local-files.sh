#!/bin/bash
# Asks the user before Claude reads a file that was given to a local tool by its path (#49).
#
# Such a call keeps the text from Claude, as long as Claude does not open the input or the output.
# This remembers both paths for the session. Before Read, Edit, Grep or a shell command that reads
# one of them, Claude Code then asks the user; where nobody can answer, it refuses. After the user
# has allowed it once, the file is forgotten: Claude has seen it.
#
# It notices mistakes, and is no barrier: a command can read a file without naming it, and a copy
# is another file. The README says so.
#
# Runs before and after many tool calls, so it ends at once when there is nothing to remember.

set -u
MEMORY="${CLAUDE_PLUGIN_DATA:-$HOME/Library/Caches/omlx-connector}/local-files"
INPUT=$(cat)
[[ -d "$MEMORY" || "$INPUT" == *'"output_path"'* ]] || exit 0
[[ -x /usr/bin/jq ]] || exit 0   # part of macOS since 15

{ for field in EVENT SESSION TOOL FOLDER FILE SEARCHED MODE COMMAND IN OUT; do IFS= read -r -d '' "$field" || exit 0; done; } \
    < <(/usr/bin/jq --raw-output0 '(.tool_input // {}) as $in | [.hook_event_name, .session_id, .tool_name, .cwd,
        $in.file_path, $in.path, $in.output_mode, $in.command, $in.input_path, $in.output_path] | .[] | strings // ""' <<< "$INPUT" 2>/dev/null)
[[ "$SESSION" =~ ^[0-9A-Za-z_-]+$ ]] || exit 0
LIST="$MEMORY/$SESSION"

# The real path, also of a file that does not exist yet.
real() {
    local path=$1
    [[ "$path" == "~/"* ]] && path="$HOME/${path#\~/}"
    [[ "$path" == /* ]] || path="$FOLDER/$path"
    /bin/realpath -q "$path" || printf '%s/%s\n' "$(/bin/realpath -q "$(dirname "$path")")" "$(basename "$path")"
}

if [[ "$TOOL" == mcp__*__local_* ]]; then
    [[ "$EVENT" == PreToolUse && -n "$IN" && -n "$OUT" ]] || exit 0
    umask 077
    mkdir -p "$MEMORY" || exit 0
    find "$MEMORY" -type f -mtime +30 -delete 2>/dev/null   # sessions that nobody continues
    { real "$IN"; real "$OUT"; } >> "$LIST"
    exit 0
fi
[[ -s "$LIST" ]] || exit 0

# Whether this call shows Claude the contents of $1.
shows() {
    local target
    case "$TOOL" in
        Read|Edit) target=$(real "$FILE"); [[ "$target" -ef "$1" || "$target" == "$1" ]] ;;
        Grep)
            [[ "$MODE" == content ]] || return 1
            target=$(real "${SEARCHED:-.}")
            [[ "$target" -ef "$1" || "$1" == "${target%/}"/* ]] ;;
        Bash)
            [[ "$COMMAND" == *"$(basename "$1")"* ]] \
                && [[ "$COMMAND" =~ (^|[^A-Za-z0-9_.-])(cat|bat|head|tail|less|more|nl|tac|rev|cut|sort|uniq|paste|fold|fmt|strings|xxd|od|hexdump|base64|diff|grep|egrep|fgrep|rg|ag|sed|awk|jq|perl|ruby|node|python[0-9.]*|pandoc|textutil)($|[^A-Za-z0-9_.-]) ]] ;;
        *) false ;;
    esac
}

SHOWN=""
REST=""
while IFS= read -r path; do
    if shows "$path"; then SHOWN=$path; else REST+="$path"$'\n'; fi
done < "$LIST"
[[ -n "$SHOWN" ]] || exit 0

if [[ "$EVENT" == PostToolUse ]]; then
    printf '%s' "$REST" > "$LIST"
    exit 0
fi
/usr/bin/jq -n --arg file "$SHOWN" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask",
    permissionDecisionReason: ("\($file) was given to a local model by its path, so that Claude does not see the text. "
        + "Allow this only if Claude may read it. Claude: do not look for another way to read it. Ask the user.")}}'
