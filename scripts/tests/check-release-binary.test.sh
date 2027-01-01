#!/bin/bash
# Tests for scripts/check-release-binary.sh, with small C programs instead of the server.
# Needs a Mac with the command line tools. Takes a few seconds.

set -euo pipefail

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check-release-binary.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

# The name of a real symbol of the library. This Mac may have the library, and then a program
# that uses the symbol starts here. The check must still see that it does not start elsewhere.
echo 'int span(void) __asm("_$ss10OutputSpanVMa");' > span.h
printf '#include "span.h"\nint span(void) { return 1; }\n' > span.c
clang -dynamiclib -install_name /usr/lib/swift/libswiftCompatibilitySpan.dylib span.c -o span.dylib
printf '#include <stdio.h>\nint main(void) { puts("test 1.0"); return 0; }\n' > plain.c
# Needs the symbol at every start. `volatile`, or the compiler assumes that it is there.
printf '#include <stdio.h>\n#include "span.h"\nint main(void) { int (*volatile f)(void) = span; puts(f ? "test 1.0" : "missing"); return !f; }\n' > uses.c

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

# spectra-scenario: release-binary / Every required library is listed / a program that needs only the system library
clang plain.c -o plain
expect plain 0 "starts without"

# spectra-scenario: release-binary / The library is optional and not needed to start / an optional library and both permitted search paths
clang plain.c -Wl,-weak_library,span.dylib -Wl,-rpath,/usr/lib/swift -Wl,-rpath,@loader_path -o optional
expect optional 0 "starts without"

# spectra-scenario: release-binary / A required library is not listed / the Swift library is required
clang plain.c span.dylib -o required
expect required 1 "requires /usr/lib/swift/libswiftCompatibilitySpan.dylib"

# spectra-scenario: release-binary / A required library is not listed / another library is required
clang plain.c -lsqlite3 -Wl,-needed-lsqlite3 -o unlisted
expect unlisted 1 "requires /usr/lib/libsqlite3.dylib"

# spectra-scenario: release-binary / The binary has a search path of the build machine / a search path into an application
clang plain.c -Wl,-rpath,"/Applications/Some App.app/lib" -o search-path
expect search-path 1 "searches for libraries in /Applications/Some App.app/lib"

# spectra-scenario: release-binary / The library is optional but needed to start / a program that uses the symbol at every start
clang uses.c -Wl,-weak_library,span.dylib -o optional-but-used
expect optional-but-used 1 "does not start"

# spectra-scenario: release-binary / The file has no required library / a text file
echo 'not a program' > text
expect text 1 "is ./text a macOS binary"

exit "$FAILURES"
