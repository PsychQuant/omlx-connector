#!/bin/bash
# Build dist/OmlxConnectorMCP and dist/omlx-claude as a release does, but signed only for this Mac.
#
# build-release.sh signs and publishes the result. The GitHub Actions workflow starts it on
# an older macOS. Both call this script, so both get binaries that are linked the same way.
#
# Extra arguments go to `swift build`, for example `-j 2`, also to the call that says where the
# result is, because `--scratch-path` moves it (#44).

set -euo pipefail

BINARIES=(OmlxConnectorMCP omlx-claude)
DIST_DIR="dist"

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# swift-nio and swift-collections use one symbol of libswiftCompatibilitySpan, a library that
# macOS 14 and 15 do not have. Linked as required, as Swift 6.4 does by itself, the server
# does not start there. None of the code that uses the symbol is called by this server, so
# the library can be optional.
# `-weak-l` is not enough: it makes the symbol optional and leaves the library required.
SWIFTC=$(xcrun -f swiftc)
TOOLCHAIN=$(dirname "$(dirname "$SWIFTC")")
BUILD_ARGUMENTS=(-c release --arch arm64)
for library in "$TOOLCHAIN"/lib/swift-*/macosx/libswiftCompatibilitySpan.dylib; do
    [ -f "$library" ] || continue   # a toolchain without the library cannot require it
    BUILD_ARGUMENTS+=(-Xlinker -weak_library -Xlinker "$library")
done

# `xcrun swift`, not the `swift` in PATH: it is the one of the toolchain searched above.
xcrun swift build "${BUILD_ARGUMENTS[@]}" "$@"
BUILT_DIR=$(xcrun swift build "${BUILD_ARGUMENTS[@]}" "$@" --show-bin-path)

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"
for name in "${BINARIES[@]}"; do
    [ -f "$BUILT_DIR/$name" ] || { echo "✗ built binary not found at $BUILT_DIR/$name" >&2; exit 1; }
    BINARY="$DIST_DIR/$name"
    cp "$BUILT_DIR/$name" "$BINARY"

    # The linker's debug map names every object file by its absolute path on the build
    # machine. Drop it before signing: the binary is public, those paths are not.
    strip -S "$BINARY"

    # The build adds search paths into the Xcode of this Mac. They help nobody else, and on a
    # Mac with Xcode they can hide a library that is missing everywhere else.
    otool -l "$BINARY" | sed -nE 's/^ +path (.*) \(offset [0-9]+\)$/\1/p' | while IFS= read -r path; do
        case "$path" in
            /usr/lib/swift|@loader_path) ;;
            *) install_name_tool -delete_rpath "$path" "$BINARY" ;;
        esac
    done

    # The changes above break the signature that the linker made, and Apple silicon does not
    # start a binary without a valid one.
    codesign --force --sign - "$BINARY"
done
