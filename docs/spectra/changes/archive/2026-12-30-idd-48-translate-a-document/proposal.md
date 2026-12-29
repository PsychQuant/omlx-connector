## Problem

Some documents must not reach a cloud model, and their reader needs them in another language. The tools that take file paths send a whole text in one request, which is too much for a long document, and `local_rewrite` has no way to put the original next to the translation (issue 48).

## Proposed Solution

A tool `local_translate`: a text file in, one HTML file out, with the original and the translation side by side. It works page by page, several pages at once, marks what went wrong, and replies without content, as a file call does.

## Non-Goals

- Reading PDF, Word or scanned documents. Another tool extracts the text first.
- Judging the quality of a translation.
- Continuing an interrupted translation.

## Success Criteria

- An invented document of several pages is translated by the oMLX on this Mac, in the right order, and the reply holds nothing of it.
- One page that fails does not stop the rest.

## Impact

- Affected specs: file-translation (new)
- Affected code:
  - New: Sources/OmlxConnectorMCP/Translation.swift, Tests/OmlxConnectorMCPTests/TranslationTests.swift
  - Modified: Sources/OmlxConnectorMCP/Server.swift, Sources/OmlxConnectorMCP/main.swift, plugin/skills/local-delegation/SKILL.md, plugin/CLAUDE.md, mcpb/manifest.json, mcpb/PRIVACY.md, README.md, CLAUDE.md, CHANGELOG.md
  - Removed: none
