## Problem

The seventh review of issue 48 found that a list of models that could not be read once was taken as empty until the server restarts, and that answers that arrive together each asked for it. It also found that the comparison of numbers overlooks a 9 with a mark on it, and a minus sign after a point or after a Korean letter of the block U+1100.

## Proposed Solution

The request for the list is shared and kept only when it succeeds. A digit is recognised by its first scalar. A point counts as a character after which a hyphen is unclear. The spec names what the prompt asks for and what happens to control characters.

## Non-Goals

- Counting failures before a slow progress notification has gone out.
- Hiding an API key that oMLX sends back in an escaped form.

## Success Criteria

- The new tests fail on the old code.

## Impact

- Affected specs: file-translation (modified)
- Affected code:
  - New: none
  - Modified: Sources/OmlxConnectorMCP/Translation.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/Server.swift, Tests/OmlxConnectorMCPTests/TranslationTests.swift, README.md, plugin/skills/local-delegation/SKILL.md
  - Removed: none
