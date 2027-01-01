## Problem

The sixth review of issue 48 found that a wide digit with a mark on it, such as one in a circle, stops the server. The last fix round brought this in. It also found that a differing model name costs one request for every answer, that the schema of `model` does not allow `null`, and small inexact sentences.

## Proposed Solution

Wide digits are mapped scalar by scalar. The list of models is asked for once. The schema allows `null`. Spec, README and `PRIVACY.md` are made exact.

## Non-Goals

- Removing a password from text that oMLX sends.

## Success Criteria

- The new example stops the old code.

## Impact

- Affected specs: file-translation (modified)
- Affected code:
  - New: none
  - Modified: Sources/OmlxConnectorMCP/Translation.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/Server.swift, Tests/OmlxConnectorMCPTests/TranslationTests.swift, README.md, mcpb/PRIVACY.md
  - Removed: none
