## Problem

The MCP tools are described as keeping text on this machine, but they take the text as a parameter. Claude, a cloud model, writes the call, so it has the text before the server does, and the reply puts the result in front of it too (issue 47).

## Root Cause

The promise covers what this server sends, not how the text reaches it. No tool offers another way in or out.

## Proposed Solution

Let `local_summarize`, `local_rewrite`, `local_classify` and `local_complete` take the path of an input file and the path of a new output file. The reply then names the files, sizes and time and holds nothing of the content, also when something goes wrong. Correct every description that promises more than the call does.

## Non-Goals

- Removing the `text` form. It stays for text that is not confidential.
- Keeping Claude from reading the files in another way. That is issue 49.
- Splitting a long file. Issue 48 does that for translation.
- PDF, Word or other formats that are not plain text.

## Success Criteria

- With file paths, no reply and no error holds text of the input, of the result, or of an answer from oMLX.
- Calls with `text` behave as before.
- No description says that text in a parameter stays on this machine.

## Impact

- Affected specs: file-delegation (new)
- Affected code:
  - Modified: Sources/OmlxConnectorMCP/Server.swift, Sources/OmlxConnectorMCP/ResponseFormatting.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/Version.swift, plugin/skills/local-delegation/SKILL.md, plugin/CLAUDE.md, plugin/.mcp.json, plugin/.claude-plugin/plugin.json, .claude-plugin/marketplace.json, mcpb/manifest.json, mcpb/PRIVACY.md, README.md, CLAUDE.md, CHANGELOG.md
  - New: Sources/OmlxConnectorMCP/TextFile.swift, Tests/OmlxConnectorMCPTests/FileDelegationTests.swift
  - Removed: none
