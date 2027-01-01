## Problem

The fifth review of issue 48 found that the name of the model in the reply is taken from the answer of oMLX without a check, so an answer could bring text of the document into the reply; an earlier round had rejected this for a reason that was wrong. It also found that a call cancelled just before the file is created still writes it, that some closing brackets and wide digits are not known to the comparison of numbers, and sentences of the spec and of the README that are not exact.

## Proposed Solution

A name that was not asked for is passed on only when oMLX lists it. The check for a cancelled call moves into the function that writes the file, before it is created and before it is complete. Closing brackets are recognised by their Unicode category. Spec and README are made exact.

## Non-Goals

- Refusing text to another machine over http without a key. `OMLX_ALLOW_REMOTE=1` permits it, and issue 66 decided where that ends.

## Success Criteria

- Every new example has a test that fails without the change.

## Impact

- Affected specs: file-translation (modified)
- Affected code:
  - New: none
  - Modified: Sources/OmlxConnectorMCP/Translation.swift, Sources/OmlxConnectorMCP/Server.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/TextFile.swift, Tests/OmlxConnectorMCPTests/TranslationTests.swift, README.md
  - Removed: none
