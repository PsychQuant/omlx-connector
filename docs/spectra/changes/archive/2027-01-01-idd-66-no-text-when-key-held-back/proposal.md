## Problem

With a key, and an `http` address on another machine, the MCP server holds the key back but sends the request. The text crosses the network unencrypted, for a request that oMLX refuses (issue 66).

## Root Cause

The check of the address decides only about the header, and the check of a redirect compares only the host.

## Proposed Solution

Stop the call before the request when the key may not be sent. Do not follow a redirect from `https` to `http` on another machine.

## Non-Goals

- Refusing `http` when there is no key. `OMLX_ALLOW_REMOTE=1` is the consent, and the server there may need no key.
- `omlx-claude`, which hands the address to `omlx launch` (issue 8).

## Success Criteria

- A server that records the requests receives none, for a listing and for a completion.
- Every new example has a test that fails without the change.

## Impact

- Affected specs: server-credential
- Affected code:
  - Modified: Sources/OmlxConnectorMCP/OmlxClient.swift, Tests/OmlxConnectorMCPTests/AuthTokenTests.swift, Tests/OmlxConnectorMCPTests/RedirectGateTests.swift, README.md, CLAUDE.md, CHANGELOG.md, mcpb/PRIVACY.md
  - New: none
  - Removed: none
