## Problem

The second review of issue 48 found seven defects:

- A minus sign or point directly after a Chinese or Japanese character is not read, so the comparison of numbers is wrong for the language that the tool is used for most.
- Chrome can send the output page to its translation service.
- One refused page and one slow page at the start end the whole call.
- After four failures in a row, sending starts again when a running request succeeds, but with fewer requests at a time, and the spec says that no more is sent.
- Invisible characters get around the limit for `language`.
- No test covers that the client gets the progress.
- Four examples stand outside their scenario, and README and `PRIVACY.md` promise a little too much.

## Proposed Solution

Only a letter of a script with spaces between words blocks a sign or a point. The page has both markers against translation. Any three failures at the start end the call, and the first one only when it is about the model or the server. Sending starts again after a success, with four at a time, and the spec says so. `language` is counted in Unicode scalars, without invisible ones. A test runs client and server over a transport in memory.

## Non-Goals

- Sending a failed page again.

## Success Criteria

- Every new example has a test that fails without the change.

## Impact

- Affected specs: file-translation (modified)
- Affected code:
  - New: none
  - Modified: Sources/OmlxConnectorMCP/Translation.swift, Sources/OmlxConnectorMCP/Server.swift, Tests/OmlxConnectorMCPTests/TranslationTests.swift, README.md, mcpb/PRIVACY.md
  - Removed: none
