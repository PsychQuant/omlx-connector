#!/bin/bash
# Check that a built binary does not need a library that macOS 14 or 15 lacks.
#
#   scripts/check-release-binary.sh dist/OmlxConnectorMCP
#
# A binary can say `minos 14.0` and still need a library that macOS 14 does not have. It
# then stops before it runs any code. The Mac that builds a release is newer and has the
# library, so nothing there shows the problem.
#
# Not checked: a function that a newer macOS added to a library that macOS 14 has. Swift
# refuses to compile a call to one unless the code asks for the version first. C only warns.

set -euo pipefail

BINARY=${1:?usage: check-release-binary.sh <binary>}
[ -f "$BINARY" ] || { echo "✗ no such file: $BINARY" >&2; exit 1; }

# Everything the binary may require: what v0.2.1 required, all of it part of macOS 14.
# Before you add a library here, make sure that macOS 14 has it.
REQUIRED_LIBRARIES="
/System/Library/Frameworks/CFNetwork.framework/Versions/A/CFNetwork
/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation
/System/Library/Frameworks/CryptoKit.framework/Versions/A/CryptoKit
/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation
/System/Library/Frameworks/Network.framework/Versions/A/Network
/usr/lib/libSystem.B.dylib
/usr/lib/libc++.1.dylib
/usr/lib/libobjc.A.dylib
/usr/lib/swift/libswiftCore.dylib
/usr/lib/swift/libswiftDarwin.dylib
/usr/lib/swift/libswiftDispatch.dylib
/usr/lib/swift/libswiftRegexBuilder.dylib
/usr/lib/swift/libswiftSystem.dylib
/usr/lib/swift/libswift_Concurrency.dylib
/usr/lib/swift/libswift_StringProcessing.dylib
"
# Any other search path is a folder of the Mac that built the binary.
SEARCH_PATHS="
/usr/lib/swift
@loader_path
"

LOAD_COMMANDS=$(otool -l "$BINARY")
FAILED=0
fail() { echo "✗ $1" >&2; FAILED=1; }
listed() { printf '%s' "$2" | grep -qxF -- "$1"; }

# Prints the value of field $2 in every load command $1, without the "(offset N)" after it.
values() {
    printf '%s\n' "$LOAD_COMMANDS" \
        | awk -v command="$1" -v field="$2" \
            '$1 == "cmd" { current = $2 } current == command && $1 == field' \
        | sed -E "s/^ *$2 (.*) \(offset [0-9]+\)\$/\1/"
}

LIBRARIES=$(values LC_LOAD_DYLIB name)
[ -n "$LIBRARIES" ] || fail "no required libraries found; is $BINARY a macOS binary?"
while IFS= read -r library; do
    [ -z "$library" ] || listed "$library" "$REQUIRED_LIBRARIES" \
        || fail "requires $library, which an older macOS may not have"
done <<< "$LIBRARIES"

while IFS= read -r path; do
    [ -z "$path" ] || listed "$path" "$SEARCH_PATHS" \
        || fail "searches for libraries in $path"
done <<< "$(values LC_RPATH path)"

# An optional library is not enough: one symbol that is still required stops the start too.
# So start a copy that cannot find the libraries that macOS 14 does not have.
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
COPY="$WORK/$(basename "$BINARY")"
cp "$BINARY" "$COPY"
while IFS= read -r library; do
    case "$library" in
        */libswiftCompatibility*)
            install_name_tool -change "$library" /nonexistent/missing.dylib "$COPY" 2> "$WORK/log" \
                || { cat "$WORK/log" >&2; exit 1; } ;;
    esac
done <<< "$LIBRARIES
$(values LC_LOAD_WEAK_DYLIB name)"
codesign --force --sign - "$COPY" 2> "$WORK/log" || { cat "$WORK/log" >&2; exit 1; }
if ! OUTPUT=$("$COPY" --version 2>&1); then
    fail "does not start without libswiftCompatibility*:"
    printf '%s\n' "$OUTPUT" | head -5 >&2
fi

[ "$FAILED" = 0 ] || exit 1
echo "✓ $BINARY requires only listed libraries and starts without libswiftCompatibility* ($OUTPUT)"
