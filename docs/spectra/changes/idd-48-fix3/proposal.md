## Problem

The third review of issue 48 found that correct translations such as `介白素-6` and `2019年-2020年` are reported as missing numbers, because a hyphen after a Chinese character always counts as a minus sign. It also found two sentences of the spec that do not fit the code, a password that an error can show, and invisible characters that `language` still accepts.

## Proposed Solution

The sign of a number is a minus, none, or unclear. An unclear one matches with and without the sign. The spec names closing brackets only, and says that a refusal also shows that the server is back. The error shows the address without user and password. Every character that Unicode calls ignorable is refused in `language`.

## Non-Goals

- Telling a minus sign from a hyphen by the meaning of the text. A minus sign that gets lost in a translation from Chinese is found only when the original has a space before it.

## Success Criteria

- Every new example has a test that fails without the change.

## Impact

- Affected specs: file-translation (modified)
- Affected code:
  - New: none
  - Modified: Sources/OmlxConnectorMCP/Translation.swift, Sources/OmlxConnectorMCP/OmlxClient.swift, Sources/OmlxConnectorMCP/Server.swift, Tests/OmlxConnectorMCPTests/TranslationTests.swift
  - Removed: none
