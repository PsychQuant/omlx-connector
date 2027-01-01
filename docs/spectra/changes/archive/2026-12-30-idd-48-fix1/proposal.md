## Problem

The first review of issue 48 found that a model that cannot be used was asked once for every page, that an answer of white space counted as a translation, that the comparison of numbers missed a lost minus sign and reported numbers after an abbreviation, and that the file said "on this machine" also for a remote server.

## Proposed Solution

A status that is about the model or the server ends the call. When the server disappears later, the rest is not sent and what is there is kept. White space counts as no answer. The comparison knows the minus sign and the point of an abbreviation. The number of parts and the length of `language` have a limit.

## Non-Goals

- A check of anything but numbers.

## Success Criteria

- Every new example has a test that fails without the change.

## Impact

- Affected specs: file-translation (modified)
- Affected code:
  - New: none
  - Modified: Sources/OmlxConnectorMCP/Translation.swift, Sources/OmlxConnectorMCP/Server.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/main.swift, Sources/OmlxConnectorMCP/Version.swift, Tests/OmlxConnectorMCPTests/TranslationTests.swift, README.md, mcpb/PRIVACY.md
  - Removed: none
