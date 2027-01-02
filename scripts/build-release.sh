#!/bin/bash
# Build, sign, notarize, and pack the release artifacts.
#
# oMLX is Apple-silicon only, so this builds arm64 exclusively — a universal binary
# would carry an x86_64 slice that can never run against a working oMLX server.
#
# Produces:
#   dist/OmlxConnectorMCP              signed + notarized binary (GitHub release asset)
#   dist/OmlxConnectorMCP.sha256
#   dist/omlx-claude                   signed + notarized binary (GitHub release asset)
#   dist/omlx-claude.sha256
#   mcpb/omlx-connector-<version>.mcpb  Claude Desktop bundle
#   mcpb/omlx-connector-<version>.mcpb.sha256
#
# The .mcpb bundle carries the MCP server only. Claude Desktop has no terminal, so
# a command-line launcher would be dead weight inside it — omlx-claude reaches
# users through the plugin's session-start hook or `make install-omlx-claude`.
#
# Required environment:
#   DEVELOPER_ID    Developer ID Application certificate SHA-1 fingerprint
#   NOTARY_PROFILE  notarytool keychain profile name
#
# Optional:
#   SKIP_NOTARIZE=1  sign but do not submit to Apple (faster local iteration)

set -euo pipefail

BINARY_NAME="OmlxConnectorMCP"
LAUNCHER_NAME="omlx-claude"
RELEASE_BINARIES=("$BINARY_NAME" "$LAUNCHER_NAME")
BUNDLE_NAME="omlx-connector"
DIST_DIR="dist"
MCPB_DIR="mcpb"

unset CDPATH   # a relative `cd` operand consults CDPATH; a decoy tree there would relocate this script
cd "$(dirname "${BASH_SOURCE[0]}")/.."

: "${DEVELOPER_ID:?DEVELOPER_ID not set — see README 'Signing & notarization'}"
if [ "${SKIP_NOTARIZE:-}" != "1" ]; then
    : "${NOTARY_PROFILE:?NOTARY_PROFILE not set — see README 'Signing & notarization'}"
fi

# The hermetic suite gates the release. CLAUDE.md said "set REQUIRE_FULL_SUITE=1 on a release
# path" for four review rounds while no release path ran the suite at all. This one does:
# the suite needs no oMLX server (so signing cannot fail for want of one), and the single
# case that needs DEVELOPER_ID has it here — so a skip is a failure, as the variable says.
# "No server" was false for one assertion in round 6 and is tested now (every run.sh usage
# case points OMLX_BASE_URL at a closed port). What the suite DOES run: a loopback stub
# server, a stub MCP binary, three generated mutants of check.py, and itself — once per mutant
# and once per gate probe (a number, so not written down: the last one was wrong by one).
echo "→ running the hermetic test suite (REQUIRE_FULL_SUITE=1)"
REQUIRE_FULL_SUITE=1 make test

# Anchored and comment-excluding. A plain grep takes the FIRST match anywhere in the
# file, so a commented-out `/// static let current = "0.3.0"` above a real 0.4.0 would
# pass the mirror check while both binaries reported 0.4.0 and the release was cut as
# 0.3.0.
VERSION=$(grep -E '^[[:space:]]*(public[[:space:]]+)?static let current = "[^"]+"' \
    Sources/OmlxConnectorCore/Version.swift | head -1 | cut -d'"' -f2)
[ -n "$VERSION" ] || { echo "✗ could not parse version from Version.swift" >&2; exit 1; }
echo "→ building $BINARY_NAME $VERSION (arm64)"

# --- version consistency gate -------------------------------------------------
# Version.swift is the single source of truth. A mirror that disagrees is not a
# cosmetic problem: the plugin wrapper pins the release tag by plugin.json version,
# so a mismatch sends users to a tag whose asset does not exist.
for mirror in \
    plugin/.claude-plugin/plugin.json \
    .claude-plugin/marketplace.json \
    "$MCPB_DIR/manifest.json"
do
    # Every mirror is part of this repo, so a missing one is a failure and not a skip: a
    # moved file would otherwise switch its own check off.
    [ -f "$mirror" ] || { echo "✗ version mirror not found: $mirror" >&2; exit 1; }
    # Compare the `version` KEY, not "does this string appear anywhere in the file".
    # A description, a URL, or a nested version would have satisfied the old grep.
    MIRROR_VERSION=$(python3 -c "
import json,sys
d=json.load(open(sys.argv[1]))
if 'plugins' in d and isinstance(d.get('plugins'), list) and d['plugins']:
    print(d['plugins'][0].get('version',''))
else:
    print(d.get('version',''))
" "$mirror" 2>/dev/null) || {
        echo "✗ $mirror is not readable JSON — cannot verify the version mirror" >&2
        exit 1
    }
    if [ "$MIRROR_VERSION" != "$VERSION" ]; then
        echo "✗ $mirror version is '$MIRROR_VERSION', expected '$VERSION'" >&2
        exit 1
    fi
done

# The MCP server advertises this name at runtime; Claude Desktop silently drops a
# server whose serverInfo.name disagrees with the bundle manifest, which is a
# miserable failure to diagnose from the outside.
# Lives with the MCP executable, not in the shared library: the name describes one
# command, and OmlxConnectorCore is shared by every executable in the module.
SERVER_NAME=$(grep -E '^[[:space:]]*(public[[:space:]]+)?static let mcpServerName = "[^"]+"' \
    Sources/OmlxConnectorMCP/Identity.swift | head -1 | cut -d'"' -f2)
MANIFEST_NAME=$(python3 -c "import json;print(json.load(open('$MCPB_DIR/manifest.json'))['name'])" 2>/dev/null || echo "")
# An absent or unparseable name is itself a failure, not a reason to skip the check.
# Guarding the comparison on `-n` meant a deleted or empty name turned the gate off
# exactly when it was needed — and this is the mismatch Claude Desktop reacts to by
# silently dropping the server, with no error anywhere.
if [ -z "$SERVER_NAME" ] || [ -z "$MANIFEST_NAME" ]; then
    echo "✗ could not read mcpServerName ('$SERVER_NAME') or manifest name ('$MANIFEST_NAME')" >&2
    exit 1
fi
if [ "$SERVER_NAME" != "$MANIFEST_NAME" ]; then
    echo "✗ mcpServerName ('$SERVER_NAME') != manifest name ('$MANIFEST_NAME')" >&2
    echo "  Claude Desktop drops the server entirely on this mismatch." >&2
    exit 1
fi
echo "→ version and name mirrors agree"

# --- build --------------------------------------------------------------------
scripts/build-binary.sh

# --- sign ---------------------------------------------------------------------
# Hardened runtime is required for notarization. No entitlements: neither process
# touches a TCC-protected resource — one speaks HTTP to a loopback address, the
# other execs a launcher.
echo "→ signing"
for binary in "${RELEASE_BINARIES[@]}"; do
    codesign --force --options runtime --timestamp \
        --sign "$DEVELOPER_ID" "$DIST_DIR/$binary"
    codesign --verify --strict --verbose=1 "$DIST_DIR/$binary"
done

# --- check --------------------------------------------------------------------
# Before notarization, so that a binary that cannot start on an older macOS stops here.
for binary in "${RELEASE_BINARIES[@]}"; do
    scripts/check-release-binary.sh "$DIST_DIR/$binary"
done

# --- notarize -----------------------------------------------------------------
if [ "${SKIP_NOTARIZE:-}" = "1" ]; then
    echo "→ SKIP_NOTARIZE=1, not submitting to Apple"
else
    # One submission covering both binaries, not one each. Apple notarizes every
    # Mach-O it finds in the archive, so a second executable costs no extra
    # round-trip — which is worth arranging, since each one is 2-10 minutes.
    echo "→ notarizing ${#RELEASE_BINARIES[@]} binaries (Apple round-trip is typically 2-10 minutes)"
    # The archive is built OUTSIDE the directory it archives. Writing it into
    # $DIST_DIR meant ditto was recursively reading a tree containing its own
    # growing output — depending on traversal order that yields a corrupt archive
    # or a failed build, and SKIP_NOTARIZE=1 is precisely the flag that hides it.
    NOTARIZE_TMP=$(mktemp -d "${TMPDIR:-/tmp}/omlx-notarize-XXXXXX")
    trap 'rm -rf "$NOTARIZE_TMP"' EXIT
    ZIP="$NOTARIZE_TMP/notarize.zip"
    ditto -c -k "$DIST_DIR" "$ZIP"

    # Confirm the archive actually holds both binaries before spending an Apple
    # round-trip on it. A short archive still notarizes fine — it just silently
    # leaves one binary unnotarized, which surfaces on a user's machine, not here.
    #
    # Not `unzip | grep -q`: grep ends at the first match, unzip then fails on the closed pipe,
    # and pipefail turns that into "missing". It did so in 79 of 300 runs on a good archive.
    LISTING=$(unzip -l "$ZIP")
    for binary in "${RELEASE_BINARIES[@]}"; do
        grep -q "[/ ]$binary\$" <<<"$LISTING" \
            || { echo "✗ $binary missing from the notarization archive" >&2; exit 1; }
    done

    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    rm -rf "$NOTARIZE_TMP"
    trap - EXIT
    # Stapling is deliberately skipped: `stapler staple` does not support a bare
    # Mach-O. Gatekeeper resolves the notarization online instead.
fi

# --- checksums (after signing, which changes the bytes) -----------------------
for binary in "${RELEASE_BINARIES[@]}"; do
    ( cd "$DIST_DIR" && shasum -a 256 "$binary" > "${binary}.sha256" )
done

# --- mcpb bundle --------------------------------------------------------------
# Ship the already-signed binary so the bundle carries a notarized executable.
# Only the MCP server goes in: Claude Desktop has no terminal for omlx-claude to
# be typed into, so shipping it here would add weight nobody could reach.
echo "→ packing mcpb bundle"
mkdir -p "$MCPB_DIR/server"
rm -f "$MCPB_DIR/server/$BINARY_NAME"   # fresh inode: codesign hashes are cached per inode
cp "$DIST_DIR/$BINARY_NAME" "$MCPB_DIR/server/$BINARY_NAME"

( cd "$MCPB_DIR" \
    && mcpb validate manifest.json \
    && rm -f "${BUNDLE_NAME}-${VERSION}.mcpb" \
    && mcpb pack . "${BUNDLE_NAME}-${VERSION}.mcpb" \
    && shasum -a 256 "${BUNDLE_NAME}-${VERSION}.mcpb" > "${BUNDLE_NAME}-${VERSION}.mcpb.sha256" )

echo
for binary in "${RELEASE_BINARIES[@]}"; do
    echo "✓ $DIST_DIR/$binary  ($VERSION)"
    cat "$DIST_DIR/${binary}.sha256"
done
echo "✓ $MCPB_DIR/${BUNDLE_NAME}-${VERSION}.mcpb"
cat "$MCPB_DIR/${BUNDLE_NAME}-${VERSION}.mcpb.sha256"
echo
# Every asset named here is matched by exact filename downstream — the plugin's
# wrapper and session-start hook both look the binaries up by name — so an
# omission surfaces as a download error pointing nowhere useful.
echo "Next: gh release create v$VERSION \\"
for binary in "${RELEASE_BINARIES[@]}"; do
    echo "        $DIST_DIR/$binary $DIST_DIR/${binary}.sha256 \\"
done
echo "        $MCPB_DIR/${BUNDLE_NAME}-${VERSION}.mcpb $MCPB_DIR/${BUNDLE_NAME}-${VERSION}.mcpb.sha256"
