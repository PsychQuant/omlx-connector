## Problem

The first review of issue 21 found that the key can still get into a message: a refused redirect showed its whole target. It also found a proxy that can apply to requests for this machine, messages that show a password in the configured address, and advice that does not fit an address on another machine.

## Root Cause

The key was removed in one branch of the error handling only, and only in the exact form in which it was sent.

## Proposed Solution

Clean all text from the server in one function, and name addresses by scheme, host and port. Connect to this machine without a proxy. Test the built program with the variable set.

## Non-Goals

- Finding the key in every possible encoding inside an error text of oMLX.
- The key on the command line of `bin/claude-local` (issue 8). The README warns about it.

## Success Criteria

- Every new example has a test that fails without the change.

## Impact

- Affected specs: server-credential
- Affected code:
  - Modified: Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/ResponseFormatting.swift, Tests/OmlxConnectorMCPTests/AuthTokenTests.swift, README.md, CLAUDE.md, CHANGELOG.md
  - New: none
  - Removed: none
