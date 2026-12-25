#!/bin/bash
# Tests for scripts/check-release-binary.sh, with small C programs instead of the server.
# Needs a Mac with the command line tools. Takes a few seconds.

set -euo pipefail

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check-release-binary.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

echo 'int span(void) { return 1; }' > span.c
clang -dynamiclib -install_name /usr/lib/swift/libswiftCompatibilitySpan.dylib span.c -o span.dylib
printf '#include <stdio.h>\nint main(void) { puts("test 1.0"); return 0; }\n' > plain.c
# Uses the library at every start. Linked as optional, it finds nothing there and crashes.
printf '#include <stdio.h>\nint span(void);\nint main(void) { printf("%%d\\n", span()); return 0; }\n' > uses.c

FAILURES=0
# expect <name> <exit code> <text in the output>
expect() {
    local code=0 output
    output=$("$CHECK" "./$1" 2>&1) || code=$?
    if [ "$code" = "$2" ] && printf '%s' "$output" | grep -qF -- "$3"; then
        echo "ok   $1"
    else
        echo "FAIL $1: exit $code, expected $2 and \"$3\""
        printf '%s\n' "$output" | sed 's/^/     /'
        FAILURES=1
    fi
}

clang plain.c -o plain
expect plain 0 "starts without"

clang plain.c -Wl,-weak_library,span.dylib -Wl,-rpath,/usr/lib/swift -Wl,-rpath,@loader_path -o optional
expect optional 0 "starts without"

clang plain.c span.dylib -o required
expect required 1 "requires /usr/lib/swift/libswiftCompatibilitySpan.dylib"

clang plain.c -lsqlite3 -Wl,-needed-lsqlite3 -o unlisted
expect unlisted 1 "requires /usr/lib/libsqlite3.dylib"

clang plain.c -Wl,-rpath,"/Applications/Some App.app/lib" -o search-path
expect search-path 1 "searches for libraries in /Applications/Some App.app/lib"

clang uses.c -Wl,-weak_library,span.dylib -o optional-but-used
expect optional-but-used 1 "does not start"

echo 'not a program' > text
expect text 1 "is ./text a macOS binary"

exit "$FAILURES"
