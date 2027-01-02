#!/bin/bash
# Asks the user before Claude reads a file that was given to a local tool by its path (#49).
#
# Such a call keeps the text from Claude, as long as Claude does not open the input or the output.
# This remembers both paths for the session. Before Read, Edit, Grep or a shell command shows one
# of them, Claude Code then asks the user; where nobody can answer, it refuses. After the user has
# let Claude read a file, that file is forgotten.
#
# It notices mistakes, and is no barrier: a command can read a file in ways that no list has, and
# a copy is another file. The README says so.
#
# Runs before and after many tool calls, so it ends at once when there is nothing to remember, and
# starts no program for each path.

set -u
MEMORY="${CLAUDE_PLUGIN_DATA:-$HOME/Library/Caches/omlx-connector}/local-files"
INPUT=$(cat)
[[ -d "$MEMORY" || "$INPUT" == *'"output_path"'* ]] || exit 0
[[ -x /usr/bin/jq ]] || exit 0   # part of macOS since 15

{ for field in EVENT SESSION TOOL FOLDER FILE SEARCHED MODE GLOB COMMAND IN OUT; do
    IFS= read -r -d '' "$field" || exit 0; done; } \
    < <(/usr/bin/jq --raw-output0 '(.tool_input // {}) as $in | [.hook_event_name, .session_id, .tool_name, .cwd,
        $in.file_path, $in.path, $in.output_mode, $in.glob, $in.command, $in.input_path, $in.output_path]
        | .[] | strings // "" | gsub("\u0000"; " ")' <<< "$INPUT" 2>/dev/null)
[[ "$SESSION" =~ ^[0-9A-Za-z_-]+$ ]] || exit 0
LIST="$MEMORY/$SESSION"   # a folder with one file for each path, so that calls at the same time do not collide

full() {
    local path=$1
    [[ "$path" == "~/"* ]] && path="$HOME/${path#\~/}"
    [[ "$path" == /* ]] || path="$FOLDER/$path"
    printf '%s' "$path"
}

# Keeps the real path, also of a file that does not exist yet, and the name that Claude used.
remember() {
    local path real entry
    path=$(full "$1")
    real=$(/bin/realpath -q "$path") || real="$(/bin/realpath -q "$(dirname "$path")")/${path##*/}"
    entry="$LIST/$(/sbin/md5 -q -s "$real")"
    printf '%s\0%s\0' "$real" "${path##*/}" > "$entry.$$" && mv -f "$entry.$$" "$entry"
}

if [[ "$TOOL" == mcp__*__local_* ]]; then
    [[ "$EVENT" == PreToolUse && -n "$IN" && -n "$OUT" ]] || exit 0
    umask 077
    find "$MEMORY" -mindepth 1 -mtime +30 -delete 2>/dev/null   # sessions that nobody continues
    mkdir -p "$LIST" 2>/dev/null || exit 0
    remember "$IN"
    remember "$OUT"
    exit 0
fi
[[ -d "$LIST" ]] || exit 0

shopt -s nocasematch   # as the disk of a Mac does
NAMES=""       # the parts of a command that show a file which they name
WORDS=()       # files that these parts name in another way: by a link or a pattern
FOLDERS=()     # folders whose files a search shows
GLOBS=()       # only files like these, when there are any

# The words of $1 that are paths, with patterns expanded. Nothing is run.
paths() {
    local word
    while IFS= read -r word; do
        [[ -n "$word" ]] || continue
        word=$(full "$word")
        if [[ "$word" == *[*?[]* ]]; then compgen -G "$word" | head -1000; elif [[ -e "$word" ]]; then printf '%s\n' "$word"; fi
    done < <(tr -s ' \t<>()=`$' '\n' <<< "$1" | head -200)
}

START='(^|[({`]|(^|[[:space:]])(xargs|-exec|sudo|time|env|nice|nohup|do|then|else)[[:space:]])[[:space:]]*([a-z_][a-z0-9_]*=[^[:space:]]*[[:space:]]+)*([^[:space:]]*/)?'
END='($|[^a-z0-9_.-])'
READERS='cat|zcat|bat|g?head|g?tail|less|more|nl|tac|rev|g?cut|sort|uniq|paste|join|comm|column|fold|fmt|pr|expand|strings|xxd|od|hexdump|base64|diff|[ef]?grep|ggrep|zgrep|rg|ag|g?sed|[gmn]?awk|jq|tr|iconv|dd|pandoc|textutil|git[[:space:]]+(show|log|blame|diff|grep|cat-file)'
SEARCH='((rg|ag)'"$END"'|git[[:space:]]+grep'"$END"'|([ef]?grep|ggrep)[[:space:]](.*[[:space:]])?(-[a-z]*r|--recursive))'
SCRIPT='(python[0-9.]*|node|ruby|perl|osascript|Rscript)[[:space:]]+([^|;&]*[[:space:]])?(-[a-z]*[ce]|-|<<)'

command_shows() {
    local command=${1//[\\\"\']/} part word   # my\ file, "my file" and my file are one name
    # A script can name the file after a ; of its own.
    if [[ "$command" =~ $START$SCRIPT ]]; then NAMES=$command; fi
    while IFS= read -r part; do
        if [[ "$part" =~ $START($READERS)$END || "$part" == *"<"* ]]; then NAMES+=$'\n'$part; else continue; fi
        [[ "$part" =~ $START$SEARCH ]] || continue
        [[ "$part" =~ [[:space:]](-[a-z]*[lcq]|--files[a-z-]*|--count)($|[[:space:]]) ]] && continue   # shows no lines
        while IFS= read -r word; do [[ -d "$word" ]] && FOLDERS+=("$(/bin/realpath -q "$word")"); done < <(paths "$part")
        [[ ${#FOLDERS[@]} -gt 0 ]] || FOLDERS=("$(/bin/realpath -q "$FOLDER")")
        while [[ "$part" =~ (--include[=[:space:]]|-g[[:space:]]*|--glob[=[:space:]])([^![:space:]][^[:space:]]*) ]]; do
            GLOBS+=("${BASH_REMATCH[2]}"); part=${part/"${BASH_REMATCH[0]}"/}; done
    done < <(tr ';|&' '\n' <<< "$command")
    # A file that a search leaves out is named, and not shown.
    while [[ "$NAMES" =~ (--exclude[=[:space:]]|-g[[:space:]]*!|--glob[=[:space:]]!)[^[:space:]]+ ]]; do
        LEFT_OUT+=" ${BASH_REMATCH[0]} "; NAMES=${NAMES/"${BASH_REMATCH[0]}"/}; done
    [[ -z "$NAMES" ]] || while IFS= read -r word; do WORDS+=("$word"); done < <(paths "$NAMES")
}
LEFT_OUT=""

case "$TOOL" in
    Read|Edit) WORDS=("$(full "$FILE")") ;;
    Grep)
        [[ "$MODE" == content ]] || exit 0
        word=$(full "${SEARCHED:-.}")
        if [[ -d "$word" ]]; then FOLDERS=("$(/bin/realpath -q "$word")"); else WORDS=("$word"); fi
        [[ -z "$GLOB" ]] || GLOBS=("$GLOB") ;;
    Bash) command_shows "$COMMAND" ;;
    *) exit 0 ;;
esac

# named: the call says which file. found: a search can come across it.
how() {
    local real=$1 name word
    for word in ${WORDS[@]+"${WORDS[@]}"}; do
        [[ "$word" -ef "$real" || "$word" == "$real" ]] && { HOW=named; return 0; }; done
    for name in "${real##*/}" "$2"; do
        name=${name//[\\\"\']/}
        [[ -n "$NAMES" && " $NAMES " == *[^a-z0-9_.-]"$name"[^a-z0-9_.-]* ]] && { HOW=named; return 0; }
        [[ "$LEFT_OUT" == *[^a-z0-9_.-]"$name "* ]] && return 1
    done
    for word in ${FOLDERS[@]+"${FOLDERS[@]}"}; do
        [[ "$real" == "${word%/}"/* ]] || continue
        HOW=found
        [[ ${#GLOBS[@]} -gt 0 ]] || return 0
        for name in "${GLOBS[@]}"; do [[ "$name" == *"{"* || "${real##*/}" == ${name##*/} ]] && return 0; done
    done
    return 1
}

SHOWN=""
for entry in "$LIST"/*; do
    [[ "${entry##*/}" == *.* ]] && continue   # not complete yet
    { IFS= read -r -d '' real && IFS= read -r -d '' given; } 2>/dev/null < "$entry" || continue
    how "$real" "$given" || continue
    if [[ "$EVENT" != PostToolUse ]]; then SHOWN+="${SHOWN:+, }$real"
    elif [[ "$HOW" == named ]]; then rm -f "$entry"; fi   # a search may have shown nothing of it
done
[[ -n "$SHOWN" ]] || exit 0
/usr/bin/jq -n --arg files "$SHOWN" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask",
    permissionDecisionReason: ("This can show Claude files that are kept for a local model: \($files). "
        + "Allow it only if Claude may read all of them. Claude: do not look for another way to read them. "
        + "Leave them out of a search, or ask the user.")}}'
