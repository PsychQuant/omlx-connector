## Problem

The fourth review of issue 48, the first by another model family, found that a call that is cancelled while the page is made still writes the file, that the original loses line breaks at the start and end of a page, that a narrow window shows the two texts below each other, that a file of millions of empty pages is divided before it is refused, and that a `model` that is not a string is ignored. It also found behaviour that the spec does not state, and examples that their tests check only in part.

## Proposed Solution

The code is corrected in these places. The spec states the settings of a request, what brings a server back, what counts as cut off, which progress is sent and which address a message shows. The tests check the whole examples.

## Non-Goals

- Judging whether `language` names a language.

## Success Criteria

- Every changed behaviour but the last check for a cancelled call has a test that fails without the change. That check stands between two steps without a wait, where a test cannot cancel.

## Impact

- Affected specs: file-translation (modified)
- Affected code:
  - New: none
  - Modified: Sources/OmlxConnectorMCP/Translation.swift, Sources/OmlxConnectorMCP/Server.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/main.swift, Tests/OmlxConnectorMCPTests/TranslationTests.swift, README.md, mcpb/PRIVACY.md
  - Removed: none
