## Problem

An oMLX server can require an API key. The MCP server has no way to send one, so every tool then fails with "oMLX returned HTTP 401: API key required". The message reads as if the oMLX setup were wrong and does not say that the connector cannot send a key (issue 21).

## Root Cause

The MCP server was written against oMLX without a key, which accepts every request from this machine. Nothing reads a key from the environment, `request()` sets no credential header, and a 401 goes into the general branch that repeats the text of the server.

## Proposed Solution

Read the key from `OMLX_TOKEN`, the variable that `bin/claude-local` already uses, and send it as `Authorization: Bearer`. Send it only to the configured address: not over plain `http` to another machine, and not to another address that a redirect names. Turn a 401 into a message that says what to do.

## Non-Goals

- A field for the key in Claude Desktop. That is issue 22.
- Reading the key from the settings file of oMLX or from the macOS keychain.
- A new version number or a release.

## Success Criteria

- With a key set in oMLX and the same key in `OMLX_TOKEN`, the tools work.
- With no key or a wrong one, the error names `OMLX_TOKEN` and says what to do.
- No message that this server writes contains the key.

## Impact

- Affected specs: server-credential (new)
- Affected code:
  - Modified: Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/main.swift, Sources/OmlxConnectorMCP/Version.swift, Tests/OmlxConnectorMCPTests/RedirectGateTests.swift, README.md, CLAUDE.md, CHANGELOG.md, mcpb/PRIVACY.md
  - New: Tests/OmlxConnectorMCPTests/AuthTokenTests.swift
  - Removed: none
