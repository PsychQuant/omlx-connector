## MODIFIED Requirements

### Requirement: Messages do not contain the key

No error message of the server SHALL contain the key, also when the answer of oMLX repeats it as it is, as JSON writes it, or with control characters in it. An error that names the target of a redirect SHALL show only its scheme, host and port. A 401 message, and one that says that nothing was sent, SHALL show only the scheme, host and port of the configured address, and so no password in it. When the server names the address of oMLX, in an error, in `--ping` or in the line that it writes when it starts, it SHALL show the scheme, the host and the port and nothing else.

#### Scenario: oMLX repeats the key in an error

- **WHEN** oMLX answers with an error whose text contains the key
- **THEN** the message shows `[OMLX_TOKEN]` in its place

##### Example: an error that repeats the header

- **GIVEN** a server that answers with status 500 and the text `bad header: Bearer secret-7f3a`, and the key `secret-7f3a`
- **WHEN** the models are listed
- **THEN** the error contains `bad header: Bearer [OMLX_TOKEN]` and does not contain `secret-7f3a`

##### Example: other spellings of the key

- **GIVEN** a key with a quotation mark, a backslash and a slash in it
- **WHEN** an error of oMLX has that key with a control character inside, or as raw JSON with the characters escaped
- **THEN** the message shows `[OMLX_TOKEN]` in its place

##### Example: a redirect that repeats the key

- **GIVEN** a server that redirects to `http://u:p@sso.example:81/in?t=` followed by the key
- **WHEN** the models are listed
- **THEN** the error names `http://sso.example:81`, and contains neither the key, nor `u:p`, nor `/in`

##### Example: a password in the address

- **GIVEN** the configured address `http://user:pass@127.0.0.1`, and a server there that answers with 401
- **WHEN** the models are listed, with and without a key
- **THEN** the error names `http://127.0.0.1` with the port, and does not contain `pass@`; the same holds for a host that is not this machine, with a key


<!-- @trace
source: idd-66-no-text-when-key-held-back
updated: 2027-01-01
code:
  - Tests/OmlxConnectorMCPTests/LoopbackGateTests.swift
  - Tests/OmlxConnectorMCPTests/RedirectGateTests.swift
  - Sources/OmlxConnectorMCP/OmlxClient.swift
-->

##### Example: a server that is not there

- **GIVEN** the configured address `http://user:secret@127.0.0.1:1/v1`, and no server there
- **WHEN** a request fails
- **THEN** the error names `http://127.0.0.1:1` and not the password
