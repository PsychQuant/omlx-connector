## Problem

Six gaps in how the tools behave. Without a named model, a text can go to an OCR model. `local_classify` returns a category that the model denied. After a failed write, an error can claim that a file is empty when nobody knows. Claude Desktop has no field for an API key. A tool cannot be called by hand, although the release checklist asks for it.

## Proposed Solution

Choose only models for text, read a denial, say only what is known about a file, add the field, and add `--call`.

## Non-Goals

- Understanding the sentence in which a category is named.
- A hook that keeps the agent from reading the files.

## Success Criteria

- Every case above has a test.

## Impact

- Affected specs: file-delegation (modified), server-credential (modified), server-model-choice (new), answer-to-category (new), server-command-line (new)
- Affected code:
  - New: Tests/OmlxConnectorMCPTests/ModelChoiceTests.swift, scripts/tests/call.test.sh
  - Modified: Sources/OmlxConnectorMCP/Server.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/TextFile.swift, Sources/OmlxConnectorMCP/main.swift, Sources/OmlxConnectorMCP/Identity.swift, Tests/OmlxConnectorMCPTests/MatchCategoryTests.swift, Tests/OmlxConnectorMCPTests/FileDelegationTests.swift, Tests/OmlxConnectorMCPTests/BaseURLConfigTests.swift, mcpb/manifest.json, mcpb/PRIVACY.md, README.md, CLAUDE.md, CHANGELOG.md
  - Removed: none
