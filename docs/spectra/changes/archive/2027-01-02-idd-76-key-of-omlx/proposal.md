## Problem

Every program that starts the MCP server needs its own copy of the API key of oMLX: Claude Code in its settings, Codex in another file, and Claude Desktop has no place for it. Without a copy, every tool fails. But oMLX on this machine keeps the key in a file that the same user can read.

## Proposed Solution

When `OMLX_TOKEN` is not set, read the key from the settings of oMLX, and use it only for the address in those settings.

## Non-Goals

- `omlx-claude`. It gives the key to `omlx launch` on the command line, which has its own issues.
- Reading the file again while the server runs.

## Success Criteria

- With oMLX on this machine and no `OMLX_TOKEN`, the tools work.
- The key goes to no other port and no other machine.

## Impact

- Affected specs: server-credential (modified)
- Affected code:
  - New: Sources/OmlxConnectorMCP/OmlxKeyFile.swift, Sources/OmlxConnectorCore/OmlxSettings.swift (moved from Sources/OmlxClaude/OmlxServerFile.swift), Sources/OmlxConnectorCore/JSONText.swift
  - Modified: Sources/OmlxConnectorMCP/main.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/Identity.swift, Sources/OmlxClaude/ProbeTarget.swift, Sources/OmlxClaude/LaunchSettings.swift, mcpb/manifest.json, Tests/OmlxConnectorMCPTests/AuthTokenTests.swift, README.md, CHANGELOG.md, CLAUDE.md, mcpb/PRIVACY.md
  - Removed: none
