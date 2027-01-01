## Problem

`local_translate` is on `main` and in no release. The maintainer decided that it belongs to the tools of `bestLocalAI` and not to this connector. It has moved to its own repository. The next release would ship it, and a later removal would take a tool away from users.

## Proposed Solution

Remove the tool, its tests, its spec and every text about it. Keep what all tools use, with its tests: the short form of the address in messages, the check of the model name, and that a cancelled call leaves no file.

## Non-Goals

- A pointer to the new repository in the README: it is private for now.

## Success Criteria

- No file outside the archive of changes names the tool.
- The tests of the three shared changes pass.

## Impact

- Affected specs: file-delegation (modified), server-credential (modified), file-translation (removed)
- Affected code:
  - New: none
  - Modified: Sources/OmlxConnectorMCP/Identity.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/Server.swift, Sources/OmlxConnectorMCP/main.swift, Tests/OmlxConnectorMCPTests/AuthTokenTests.swift, Tests/OmlxConnectorMCPTests/FileDelegationTests.swift, README.md, CLAUDE.md, CHANGELOG.md, mcpb/PRIVACY.md, mcpb/manifest.json, plugin/CLAUDE.md, plugin/skills/local-delegation/SKILL.md
  - Removed: Sources/OmlxConnectorMCP/Translation.swift, Tests/OmlxConnectorMCPTests/TranslationTests.swift
