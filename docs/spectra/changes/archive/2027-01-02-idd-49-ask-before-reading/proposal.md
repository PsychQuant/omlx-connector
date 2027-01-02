## Why

A file call keeps a text from Claude only as long as Claude does not open the files. The skill says so, and nothing stopped a mistake (#49).

## What Changes

- The plugin remembers the input and the output of each file call for the session.
- Claude Code asks the user before Claude reads one of them.

## Non-Goals

- A barrier against a model that wants to read the file. A shell command can read a file without naming it.
- Files of bestOCR (bestLocalAI/bestOCR#78). It has tools and a plugin of its own.

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `file-delegation`: Claude Code asks before Claude reads a file of a file call

## Impact

- Affected specs: `file-delegation`
- Affected code:
  - New: plugin/hooks/local-files.sh, scripts/tests/local-files.test.sh
  - Modified: plugin/hooks/hooks.json, plugin/skills/local-delegation/SKILL.md, README.md, CLAUDE.md, CHANGELOG.md
  - Removed: (none)
