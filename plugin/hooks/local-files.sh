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

NAMES=""       # the parts of a command that show a file which they name
WORDS=()       # files that these parts name in another way: by a link or a pattern
# Searches, each with its own limits, at the same index. Lists have one entry on each line.
IN_FOLDERS=() ONLY=() WITHOUT=()

# The words of $1 that are paths, with patterns expanded. Nothing is run.
paths() {
    local word
    while IFS= read -r word; do
        [[ -n "$word" ]] || continue
        word=$(full "$word")
        if [[ "$word" == *[*?[]* ]]; then compgen -G "$word" | head -1000; elif [[ -e "$word" ]]; then printf '%s\n' "$word"; fi
    done < <(tr -s ' \t<>()=`$' '\n' <<< "$1" | head -200)
}

# search <folders> <patterns, with ! for files that it leaves out>
# A pattern that is more than a name with * and ? is not read: then the search counts as one of all files.
search() {
    local pattern only="" without=""
    while IFS= read -r pattern; do
        case "$pattern" in
            "") ;;
            '!'*[][{}/,\\]*) ;;
            '!'*) without+="${pattern#!}"$'\n' ;;
            *[][{}/,\\]*) only+='*'$'\n' ;;
            *) only+="$pattern"$'\n' ;;
        esac
    done <<< "$2"
    IN_FOLDERS+=("$1") ONLY+=("$only") WITHOUT+=("$without")
}

START='(^|[({`]|(^|[[:space:]])(xargs|-exec|sudo|time|env|nice|nohup|do|then|else)[[:space:]])[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*([^[:space:]]*/)?'
END='($|[^A-Za-z0-9_.-])'
READERS='cat|zcat|bat|g?head|g?tail|less|more|nl|tac|rev|g?cut|sort|uniq|paste|join|comm|column|fold|fmt|pr|expand|strings|xxd|od|hexdump|base64|diff|[ef]?grep|ggrep|zgrep|rg|ag|g?sed|[gmn]?awk|jq|tr|iconv|dd|pandoc|textutil|git[[:space:]]+(show|log|blame|diff|grep|cat-file)'
SEARCHES='((rg|ag)'"$END"'|git[[:space:]]+grep'"$END"'|([ef]?grep|ggrep)[[:space:]](.*[[:space:]])?(-[A-Za-z]*[rR]|--(dereference-)?recursive))'
SCRIPT='(python[0-9.]*|node|ruby|perl|osascript|Rscript|(ba|z|da)?sh)[[:space:]]+([^|;&]*[[:space:]])?(-[A-Za-z]*[ceE]|-|<<)'
# Only options whose letters are all known: in `-tcpp` the c is a part of a value, and so is what
# follows the r of rg.
no_lines() {
    local letters='rRnHhiIswEFPv'
    [[ "$1" =~ $START(rg|ag)$END ]] && letters='nHiIswFPv'
    [[ "$1" =~ [[:space:]](-[$letters]*[lcq][${letters}lcq]*|--files|--files-with(out)?-match(es)?|--count|--quiet)($|[[:space:]]) ]]
}
LIMIT='(^|[[:space:]])(--include|--exclude|--glob|-g)[=[:space:]]*([^[:space:]]+)'

# Writes each command of $1 on a line of its own. What stands in quotes is no separator, and the
# quotes go away: my\ file, "my file" and my file are one name. Comments go away too.
# This is not a whole shell. A command with a <<, a quote without an end, or a $( ) in quotes is
# written twice more, cut at every separator and not cut at all, so that it rather asks.
commands() {
    /usr/bin/awk -v RS='\001' -v q="'" '{
        out = quote = ""; unsure = index($0, "<<"); before = "\n"
        for (i = 1; i <= length($0); i++) {
            c = substr($0, i, 1)
            if (c == "\\" && quote != q) {
                i++; c = substr($0, i, 1)
                if (c == "\n") out = out (before = " "); else { out = out c; before = "x" }
                continue
            }
            if (quote == "" && c == "#" && index(" \t\n;|&(", before)) {
                while (i < length($0) && substr($0, i + 1, 1) != "\n") i++ }
            else if (quote == "" && (c == q || c == "\"")) quote = c
            else if (c == quote) quote = ""
            else if (quote != "" && index(";|&<>\n", c)) out = out " "
            else if (index(";|&", c)) out = out "\n"
            else {
                if (quote == "\"" && (c == "`" || (c == "$" && substr($0, i + 1, 1) == "("))) unsure = 1
                out = out c
            }
            before = c
        }
        print out
        if (unsure || quote != "") {
            gsub(/\\\n/, " "); gsub(/["\\]/, ""); gsub(q, ""); cut = $0
            gsub(/[;|&]/, "\n", cut); gsub(/\n/, " ")
            print cut; print
        }
    }' <<< "$1"
}

command_shows() {
    local part rest folders limits option
    if [[ "${1//[\\\"\']/}" =~ $START$SCRIPT ]]; then NAMES=${1//[\\\"\']/}; fi   # it can name the file anywhere
    while IFS= read -r part; do
        [[ "$part" =~ $START($READERS)$END || "$part" == *"<"* ]] || continue
        rest=$part limits=""
        while [[ "$rest" =~ $LIMIT ]]; do
            option=${BASH_REMATCH[3]}
            [[ "${BASH_REMATCH[2]}" != --exclude ]] || option="!$option"
            limits+="$option"$'\n'
            rest=${rest/"${BASH_REMATCH[0]}"/}
        done
        if [[ "$part" =~ $START$SEARCHES ]]; then
            no_lines "$part" && continue
            folders=""
            while IFS= read -r option; do
                [[ -d "$option" ]] && folders+="$(/bin/realpath -q "$option")"$'\n'; done < <(paths "$rest")
            search "${folders:-$(/bin/realpath -q "$FOLDER")}" "$limits"
            part=$rest   # a file that the search leaves out is named, and not shown
        fi
        NAMES+=$'\n'$part
    done < <(commands "$1")
    [[ -z "$NAMES" ]] || while IFS= read -r option; do WORDS+=("$option"); done < <(paths "$NAMES")
}

case "$TOOL" in
    Read|Edit) WORDS=("$(full "$FILE")") ;;
    Grep)
        [[ "$MODE" == content ]] || exit 0
        word=$(full "${SEARCHED:-.}")
        if [[ ! -d "$word" ]]; then WORDS=("$word")
        elif [[ "$GLOB" == *"{"* ]]; then search "$(/bin/realpath -q "$word")" ""
        else search "$(/bin/realpath -q "$word")" "$(tr -s ' ,' '\n' <<< "$GLOB")"; fi ;;
    Bash) command_shows "$COMMAND" ;;
    *) exit 0 ;;
esac

# fits <name> <patterns>
fits() {
    local pattern
    while IFS= read -r pattern; do [[ -n "$pattern" && "$1" == $pattern ]] && return 0; done <<< "$2"
    return 1
}

shopt -s nocasematch   # as the disk of a Mac does
# named: the call says which file. found: a search can come across it.
how() {
    local real=$1 name word i
    for word in ${WORDS[@]+"${WORDS[@]}"}; do
        [[ "$word" -ef "$real" || "$word" == "$real" ]] && { HOW=named; return 0; }; done
    for name in "${real##*/}" "$2"; do
        name=${name//[\\\"\']/}
        [[ -n "$NAMES" && " $NAMES " == *[^a-z0-9_.-]"$name"[^a-z0-9_.-]* ]] && { HOW=named; return 0; }
    done
    HOW=found name=${real##*/}
    for ((i = 0; i < ${#IN_FOLDERS[@]}; i++)); do
        while IFS= read -r word; do
            [[ -n "$word" && "$real" == "${word%/}"/* ]] || continue
            fits "$name" "${WITHOUT[i]}" && continue
            [[ -z "${ONLY[i]}" ]] || fits "$name" "${ONLY[i]}" || continue
            return 0
        done <<< "${IN_FOLDERS[i]}"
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
