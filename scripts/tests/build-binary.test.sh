#!/bin/bash
# Which compiler scripts/build-binary.sh uses, and which result it takes. Runs the real script
# with stand-ins for every tool, in a copy of its folder. Nothing is compiled.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/repo/scripts" "$WORK/bin" "$WORK/xcode/bin" "$WORK/xcode/lib/swift-6/macosx"
cp "$ROOT/scripts/build-binary.sh" "$WORK/repo/scripts/"
touch "$WORK/xcode/lib/swift-6/macosx/libswiftCompatibilitySpan.dylib"

# The `swift` of a toolchain: writes its name into what it builds.
compiler() {
    cat > "$2" <<STUB
#!/bin/bash
scratch=.build; where=no
for a in "\$@"; do
    [ "\${previous:-}" = --scratch-path ] && scratch=\$a
    [ "\$a" = --show-bin-path ] && where=yes
    previous=\$a
done
if [ "\$where" = yes ]; then echo "\$scratch/release"; exit 0; fi
mkdir -p "\$scratch/release"
for name in OmlxConnectorMCP omlx-claude; do echo "$1 \$*" > "\$scratch/release/\$name"; done
STUB
    chmod +x "$2"
}
compiler xcode "$WORK/xcode/bin/swift"
compiler other "$WORK/bin/swift"
cat > "$WORK/bin/xcrun" <<STUB
#!/bin/bash
if [ "\$1" = -f ]; then echo "$WORK/xcode/bin/\$2"; else exec "$WORK/xcode/bin/\$1" "\${@:2}"; fi
STUB
for tool in strip otool codesign; do printf '#!/bin/sh\nexit 0\n' > "$WORK/bin/$tool"; done
chmod +x "$WORK/bin"/*

PASSED=0 FAILED=0
# expect <name> <text in the built program> [arguments...]
expect() {
    local name=$1 wanted=$2; shift 2
    if PATH="$WORK/bin:/usr/bin:/bin" bash "$WORK/repo/scripts/build-binary.sh" "$@" > "$WORK/log" 2>&1 \
        && grep -qF -- "$wanted" "$WORK/repo/dist/OmlxConnectorMCP"; then PASSED=$((PASSED + 1)); else
        FAILED=$((FAILED + 1)); echo "  FAIL — $name: $(cat "$WORK/log" "$WORK/repo/dist/OmlxConnectorMCP" 2>&1 | head -5)"; fi
}

echo "the build script"
# spectra-scenario: release-binary / Another swift comes first in PATH / two toolchains
expect "compiles with the toolchain in which it looked for the library" "xcode build"
expect "and links that library as optional" "-weak_library -Xlinker $WORK/xcode/lib/swift-6/macosx/libswiftCompatibilitySpan.dylib"
# spectra-scenario: release-binary / The result is somewhere else / a folder of its own for the build
expect "takes the result of this build, not an older one" "--scratch-path $WORK/other" --scratch-path "$WORK/other"

echo "  $PASSED passed, $FAILED failed"
[ "$FAILED" = 0 ] && [ "$PASSED" = 3 ]
