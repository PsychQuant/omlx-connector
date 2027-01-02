# server-requests Specification

## Purpose

How the MCP server makes a request to oMLX: which address it uses, which redirects it follows, and what a failed request says. The API key has its own capability, `server-credential`.

## Requirements

### Requirement: The address is a scheme, a host and a port

The server SHALL use only the scheme, the host and the port of `OMLX_BASE_URL`. When the value has a path other than `/`, `/v1` or `/v1/`, the server SHALL NOT start. The message SHALL say that only the scheme, host and port are used, and SHALL NOT repeat the path.

#### Scenario: The address has a path

- **WHEN** the server starts with a path in `OMLX_BASE_URL`
- **THEN** it ends with a message, unless the path is one that other programs want there

##### Example: which paths are accepted

| path | the server starts |
|---|---|
| none, `/`, `/v1`, `/v1/` | yes |
| `/omlx/`, `/v1/models`, `/%76%31`, `//` | no |

#### Scenario: The host is another machine

- **WHEN** `OMLX_BASE_URL` names another machine and `OMLX_ALLOW_REMOTE` is not `1`
- **THEN** the message names the SSH forward and the section of the README about it before it names `OMLX_ALLOW_REMOTE`

##### Example: the advice for a machine of the user

- **GIVEN** the host `gpu.lan`
- **WHEN** the server refuses it
- **THEN** the message contains `over SSH` and `Using an oMLX on another Mac you own`


<!-- @trace
source: idd-31-requests-and-messages
updated: 2027-01-02
code:
  - README.md
  - Sources/OmlxConnectorMCP/Identity.swift
  - Sources/OmlxClaude/LaunchSettings.swift
  - Sources/OmlxConnectorMCP/ResponseFormatting.swift
  - Sources/OmlxConnectorMCP/OmlxClient.swift
  - Tests/OmlxConnectorMCPTests/AuthTokenTests.swift
  - Tests/OmlxConnectorMCPTests/RequestTests.swift
  - CHANGELOG.md
  - Tests/OmlxConnectorMCPTests/RedirectGateTests.swift
-->

---
### Requirement: A redirect stays with http and https

The server SHALL NOT follow a redirect to an address whose scheme is neither `http` nor `https`, also when its host is this machine.

#### Scenario: A redirect names another scheme

- **WHEN** the configured address is on this machine and the target has another scheme
- **THEN** the redirect is refused

##### Example: schemes that are refused

- **GIVEN** the configured address `http://127.0.0.1:8000`
- **WHEN** a redirect names `file://localhost/etc/hosts` or `ftp://127.0.0.1/`
- **THEN** it is not followed


<!-- @trace
source: idd-31-requests-and-messages
updated: 2027-01-02
code:
  - README.md
  - Sources/OmlxConnectorMCP/Identity.swift
  - Sources/OmlxClaude/LaunchSettings.swift
  - Sources/OmlxConnectorMCP/ResponseFormatting.swift
  - Sources/OmlxConnectorMCP/OmlxClient.swift
  - Tests/OmlxConnectorMCPTests/AuthTokenTests.swift
  - Tests/OmlxConnectorMCPTests/RequestTests.swift
  - CHANGELOG.md
  - Tests/OmlxConnectorMCPTests/RedirectGateTests.swift
-->

---
### Requirement: A failed request says what happened

Every request that fails SHALL end as an error of that call, and its message SHALL NOT be empty. The server SHALL go on running.

#### Scenario: oMLX answers with an error

- **WHEN** the status is an error and the answer has no text
- **THEN** the message says `no response body`

##### Example: an answer without text

- **GIVEN** a server that answers with status 500 and an empty body, white space, or an empty error text
- **WHEN** the models are listed
- **THEN** the error contains `500` and `no response body`

#### Scenario: The system reports nothing

- **WHEN** the system ends a request without an answer and without an error
- **THEN** the call fails and the server goes on

##### Example: neither an answer nor an error

- **GIVEN** a request that ends with no data, no response and no error
- **WHEN** its outcome is read
- **THEN** it is an error, and the call says that the system reported neither

#### Scenario: No server answers

- **WHEN** nothing listens at the configured address
- **THEN** the message says how to start oMLX, names `OMLX_BASE_URL` and the setting of the extension in Claude Desktop, and says to check the forward when the port is one

##### Example: the advice for a forwarded port

- **GIVEN** the address `http://127.0.0.1:18000`
- **WHEN** nothing listens there
- **THEN** the message contains `SSH forward` and `oMLX base URL`

<!-- @trace
source: idd-31-requests-and-messages
updated: 2027-01-02
code:
  - README.md
  - Sources/OmlxConnectorMCP/Identity.swift
  - Sources/OmlxClaude/LaunchSettings.swift
  - Sources/OmlxConnectorMCP/ResponseFormatting.swift
  - Sources/OmlxConnectorMCP/OmlxClient.swift
  - Tests/OmlxConnectorMCPTests/AuthTokenTests.swift
  - Tests/OmlxConnectorMCPTests/RequestTests.swift
  - CHANGELOG.md
  - Tests/OmlxConnectorMCPTests/RedirectGateTests.swift
-->
