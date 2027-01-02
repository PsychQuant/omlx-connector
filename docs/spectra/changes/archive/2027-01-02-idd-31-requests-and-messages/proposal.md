## Problem

Several small gaps in how the MCP server makes a request and what it says when one fails. A path in `OMLX_BASE_URL` is dropped without a word. An error without text is shown as nothing. Two messages give advice that is wrong for someone who reaches another Mac through an SSH forward. The system sometimes reports neither an answer nor an error, and the server then ends. An error can contain the API key in a spelling that is not recognised.

## Proposed Solution

Refuse a path that would be dropped, check the scheme of a redirect, give every failed request a text, and recognise more spellings of the key.

## Non-Goals

- Support for an oMLX behind a path prefix.
- A query or a fragment in `OMLX_BASE_URL`, which are still dropped.

## Success Criteria

- Each of the cases above has a test that failed before.

## Impact

- Affected specs: server-requests (new), server-credential (modified)
- Affected code:
  - New: Tests/OmlxConnectorMCPTests/RequestTests.swift
  - Modified: Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/ResponseFormatting.swift, Sources/OmlxConnectorMCP/Identity.swift, Sources/OmlxClaude/LaunchSettings.swift, Tests/OmlxConnectorMCPTests/RedirectGateTests.swift, Tests/OmlxConnectorMCPTests/AuthTokenTests.swift, README.md, CHANGELOG.md
  - Removed: none
