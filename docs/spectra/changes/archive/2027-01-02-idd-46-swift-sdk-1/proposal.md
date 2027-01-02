## Problem

An idle MCP server uses about 0.4 percent of a core, because swift-sdk 0.12.1 looks for input every 10 milliseconds. Every open Claude Code session has its own server.

## Proposed Solution

Use swift-sdk 1.0.0, which waits for input. It requires macOS 15, so the package does too. oMLX has the same requirement, so nobody loses a working setup on the same Mac.

## Non-Goals

- New features of swift-sdk 1.0.0.

## Success Criteria

- An idle server uses no measurable CPU in 40 seconds.
- The list of tools and the answers are the same as before.
- The release binary starts on macOS 15.

## Impact

- Affected specs: release-binary (modified)
- Affected code:
  - New: none
  - Modified: Package.swift, Package.resolved, Sources/OmlxConnectorMCP/Server.swift, scripts/check-release-binary.sh, scripts/build-binary.sh, .github/workflows/older-macos.yml, README.md, CLAUDE.md, CHANGELOG.md
  - Removed: none
