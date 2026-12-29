## Problem

The first review of issue 47 found that the reply still told a little about the content through sizes, that the output file could be readable for others in a shared folder, that it could be created where programs read their settings, and that the spec did not say what the output file holds.

## Proposed Solution

No size of the output in a reply. The access list that a new file takes over from its folder is removed. Hidden places and `~/Library`, except cloud folders, are refused. The spec states the content of the output file and the removal of half a file. The error for a request that takes too long says so.

## Non-Goals

- Hiding everything from a caller that goes looking: it can see the size of a file in the file system.

## Success Criteria

- Every new example has a test that fails without the change.

## Impact

- Affected specs: file-delegation (modified)
- Affected code:
  - New: none
  - Modified: Sources/OmlxConnectorMCP/Server.swift, Sources/OmlxConnectorMCP/TextFile.swift, Sources/OmlxConnectorMCP/ResponseFormatting.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Tests/OmlxConnectorMCPTests/FileDelegationTests.swift, README.md, CHANGELOG.md, mcpb/PRIVACY.md, plugin/skills/local-delegation/SKILL.md
  - Removed: none
