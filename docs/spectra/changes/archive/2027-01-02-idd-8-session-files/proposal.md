## Why

`omlx-claude` put the API key on the command line, where every user of the Mac can read it (#8), and `omlx launch` did not get the key from `OMLX_TOKEN` (#64). Some arguments were read by the wrong program (#58, #61), and two safe launches were refused (#60).

## What Changes

- The settings of a launch are in a file that only the user can read, and not on the command line.
- The file stays as long as a process or a background session uses it.
- `omlx launch` gets settings with the key of this launch. Claude Code gets the variables of the user back.
- Options after the first `--` belong to Claude Code, and a `--settings` that Claude Code may or may not read is refused.
- The proxy exemption is checked with the value that will be in force.

## Non-Goals

- Claude Code still writes to the settings of the user (#12). Every way around it that was tried costs more.

## Capabilities

### New Capabilities

- `session-files`: what `omlx-claude` gives to oMLX and Claude Code, and how

### Modified Capabilities

(none)

## Impact

- Affected specs: `session-files`
- Affected code:
  - New: Sources/OmlxClaude/SessionFolder.swift, Tests/OmlxConnectorMCPTests/SessionFolderTests.swift, scripts/tests/headed/claude-code.test.sh, scripts/tests/stubs/fake-claude-server.py
  - Modified: Sources/OmlxClaude/main.swift, Sources/OmlxClaude/LaunchSettings.swift, Sources/OmlxClaude/ManagedSources.swift, Sources/OmlxClaude/Help.swift, Sources/OmlxConnectorCore/UpstreamWorkaround.swift, Tests/OmlxConnectorMCPTests/LauncherTests.swift, scripts/tests/launcher.test.sh, README.md, CLAUDE.md, CHANGELOG.md
  - Removed: (none)
