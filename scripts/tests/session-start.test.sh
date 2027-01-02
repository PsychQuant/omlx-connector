#!/bin/bash
# What the SessionStart hook says, and to whom. Runs the real hook with a stand-in for the
# downloader, in a home folder of its own. No network.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/plugin/hooks" "$WORK/plugin/bin" "$WORK/plugin/.claude-plugin"
cp "$ROOT/plugin/hooks/session-start.sh" "$WORK/plugin/hooks/"
echo '{"version": "9.9.9"}' > "$WORK/plugin/.claude-plugin/plugin.json"
# DOES: current (nothing to do), install, fail
cat > "$WORK/plugin/bin/fetch-release-binary.sh" <<'STUB'
case "$DOES" in
    install) mkdir -p "$HOME/bin"; printf '#!/bin/sh\n' > "$HOME/bin/$1"; chmod +x "$HOME/bin/$1"
             echo "$1: installed v$2 (checksum + Developer ID verified)" >&2; echo "$2" ;;
    fail)    echo "$1: release \"v$2\" not found — install manually" >&2; [ -x "$HOME/bin/$1" ] && exit 0; exit 1 ;;
    *)       echo "$2" ;;
esac
STUB

PASSED=0 FAILED=0
# expect <name> <DOES> <on|off the PATH> <text the user sees, or "nothing"> [text that must not be there]
expect() {
    local path="/usr/bin:/bin" output shown
    [ "$3" = on ] && path="$WORK/home/bin:$path"
    output=$(env -i HOME="$WORK/home" PATH="$path" DOES="$2" bash "$WORK/plugin/hooks/session-start.sh" 2>"$WORK/err")
    local code=$?
    shown=nothing
    [ -z "$output" ] || shown=$(printf '%s' "$output" | python3 -I -c '
import json, sys
reply = json.load(sys.stdin)
assert list(reply) == ["systemMessage"], reply
print(reply["systemMessage"])') || shown="not the JSON that Claude Code shows to the user: $output"
    if [ "$code" = 0 ] && [[ "$shown" == *"$4"* ]] && { [ -z "${5:-}" ] || [[ "$shown" != *"$5"* ]]; } && [ ! -s "$WORK/err" ]; then
        PASSED=$((PASSED + 1))
    else
        FAILED=$((FAILED + 1)); echo "  FAIL — $1 (exit $code): $shown $(cat "$WORK/err")"
    fi
}

echo "the session-start hook"
if [ "$(uname -m)" != arm64 ]; then echo "  not an Apple silicon Mac: the hook does nothing"; exit 0; fi
fresh() { rm -rf "$WORK/home"; mkdir -p "$WORK/home"; }
fresh; expect "a failed first install is reported"         fail    on  'release "v9.9.9" not found'
fresh; expect "a first install is reported"                install on  "installed v9.9.9" "not on your PATH"
       expect "nothing to do, nothing to say"              current on  nothing
       expect "an update is reported"                      install on  "installed v9.9.9"
       expect "a failed update keeps the old one quietly"  fail    on  nothing
fresh; expect "a first install off the PATH says so"       install off "not on your PATH"
       expect "and says it only once"                      current off nothing

# The real downloader, with stand-ins for the network and for the signature check.
cp "$ROOT/plugin/bin/fetch-release-binary.sh" "$WORK/plugin/bin/"
echo 'exit 0' > "$WORK/plugin/bin/verify-download.sh"
mkdir -p "$WORK/net"
cat > "$WORK/net/curl" <<'STUB'
#!/bin/bash
while [ $# -gt 0 ]; do [ "$1" = -o ] && out=$2; shift; done
if [ -n "${out:-}" ]; then printf '#!/bin/sh\necho "%s"\n' "$ANSWER" > "$out"; else
    for f in omlx-claude omlx-claude.sha256; do echo "\"browser_download_url\": \"https://x/$f\""; done; fi
STUB
chmod +x "$WORK/net/curl"
# download <name> <what the program answers to --version> <installed: yes|no>
download() {
    fresh
    env -i HOME="$WORK/home" PATH="$WORK/net:/usr/bin:/bin" ANSWER="$2" \
        bash "$WORK/plugin/bin/fetch-release-binary.sh" omlx-claude "${WANTED-9.9.9}" > /dev/null 2> "$WORK/err"
    local installed=no; [ -x "$WORK/home/bin/omlx-claude" ] && installed=yes
    if [ "$installed" = "$3" ]; then PASSED=$((PASSED + 1)); else
        FAILED=$((FAILED + 1)); echo "  FAIL — $1: $(cat "$WORK/err")"; fi
}
download "the program that was asked for is installed" "omlx-claude 9.9.9" yes
download "our other program is refused" "OmlxConnectorMCP 9.9.9" no
download "another version is refused" "omlx-claude 9.9.8" no
WANTED="" download "a program without a version is refused" "omlx-claude " no
WANTED="" download "the newest release is installed when no version is asked for" "omlx-claude 9.9.8" yes

# spectra-scenario: release-binary / The Mac has an older macOS / macOS 14
printf '#!/bin/sh\necho 14.7\n' > "$WORK/net/sw_vers"; chmod +x "$WORK/net/sw_vers"
download "nothing is installed on a macOS that is too old" "omlx-claude 9.9.9" no
if grep -q "needs macOS 15, and this Mac has 14.7" "$WORK/err"; then PASSED=$((PASSED + 1)); else
    FAILED=$((FAILED + 1)); echo "  FAIL — and the message says why: $(cat "$WORK/err")"; fi
rm "$WORK/net/sw_vers"

# marker <name> <marker, or "none"> <what the installed program answers> <version afterwards> [its script]
marker() {
    fresh; mkdir -p "$WORK/home/bin"
    printf '#!/bin/sh\n%s\n' "${5:-echo "$3"}" > "$WORK/home/bin/omlx-claude"; chmod +x "$WORK/home/bin/omlx-claude"
    [ "$2" = none ] || printf '%s\n' "$2" > "$WORK/home/bin/.omlx-claude.version"
    local version
    version=$(env -i HOME="$WORK/home" PATH="$WORK/net:/usr/bin:/bin" ANSWER="omlx-claude 9.9.9" \
        bash "$WORK/plugin/bin/fetch-release-binary.sh" omlx-claude 9.9.9 2> "$WORK/err")
    if [ "$version" = "$4" ]; then PASSED=$((PASSED + 1)); else
        FAILED=$((FAILED + 1)); echo "  FAIL — $1: '$version' $(cat "$WORK/err")"; fi
}
marker "an older program is updated"                      1.0.0     "omlx-claude 1.0.0"  9.9.9
marker "a newer program is kept"                          10.0.0    "omlx-claude 10.0.0" 10.0.0
marker "a marker that is a word is ignored"               broken    "omlx-claude 1.0.0"  9.9.9
marker "and the program is asked instead"                 broken    "omlx-claude 10.0.0" 10.0.0
marker "so is half a marker"                              1.        "omlx-claude 10.0.0" 10.0.0
marker "and an empty one"                                 ""        "omlx-claude 1.0.0"  9.9.9
marker "without a marker the program is asked"            none      "omlx-claude 10.0.0" 10.0.0
marker "a program that gives no version is replaced"      none      "no idea"            9.9.9
marker "a version before a release is one too"            10.0.0-rc.1 "omlx-claude 1.0.0" 10.0.0-rc.1
marker "two versions in one marker are none"              $'10.0.0\n10.0.0' "omlx-claude 1.0.0" 9.9.9
marker "a line end of Windows is no damage"               $'10.0.0\r'      "omlx-claude 1.0.0" 10.0.0
marker "only the first line of an answer counts"          none "" 10.0.0 'echo omlx-claude 10.0.0; echo more 1.0.0'
marker "a program that prints without end is stopped"     none "" 10.0.0 'exec yes "omlx-claude 10.0.0"'
marker "a program that hangs is stopped"                  none "" 9.9.9  'exec sleep 60'

echo "  $PASSED passed, $FAILED failed"
[ "$FAILED" = 0 ] && [ "$PASSED" = 28 ]
