## Problem

`scripts/build-binary.sh` looks for a library in the toolchain that `xcrun` finds and compiles with the `swift` that comes first in `PATH`. These can differ. It also asks for the folder of the result without the extra arguments, so with `--scratch-path` it can take an older binary.

## Proposed Solution

Compile with `xcrun swift`, and pass the same arguments to both calls.

## Non-Goals

- A way to choose another toolchain. `TOOLCHAINS` does that for `xcrun`.

## Success Criteria

- A test with two toolchains and one with an older result, which both failed before.

## Impact

- Affected specs: release-binary (modified)
- Affected code:
  - New: scripts/tests/build-binary.test.sh
  - Modified: scripts/build-binary.sh, CHANGELOG.md, CLAUDE.md
  - Removed: none
