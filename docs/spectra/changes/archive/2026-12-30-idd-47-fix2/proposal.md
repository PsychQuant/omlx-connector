## Problem

The second review of issue 47 found a second path to `~/Library` that was not refused, an error that said that half a file was removed without checking it, a wrong number in the error for the time limit, a moment in which the new file had the access list of its folder, and two documents that did not list all fields of a reply (issue 53).

## Proposed Solution

`~/Library` is recognised by the identity of the folder. Half a file that cannot be removed is emptied. The error names the limit as it was set and the address. The file is created without the access list. The documents list the fields.

## Non-Goals

- A password in `OMLX_BASE_URL` in other messages (issues 29 and 51).

## Success Criteria

- Every new example has a test that fails without the change.

## Impact

- Affected specs: file-delegation (modified)
- Affected code:
  - New: none
  - Modified: Sources/OmlxConnectorMCP/TextFile.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Tests/OmlxConnectorMCPTests/FileDelegationTests.swift, README.md, mcpb/PRIVACY.md
  - Removed: none
