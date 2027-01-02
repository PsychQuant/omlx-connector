# server-credential Specification

## Purpose

An oMLX server can require an API key. This capability describes how the MCP server gets the key, when it sends it, when it holds it back, and what it says when oMLX refuses a request.

### Terms

- **The key** is the value of the environment variable `OMLX_TOKEN` without the whitespace around it. When nothing is left, it is the key in the settings of oMLX, if that is allowed (see below), or there is none.
- **The settings of oMLX** are the file `settings.json` in the folder that `OMLX_BASE_PATH` names, or else the one that the oMLX app wrote into `~/Library/Application Support/oMLX/base-path`, or else `~/.omlx`.
- **The configured address** is the scheme, host and port of `OMLX_BASE_URL`, or `http://127.0.0.1:8000` when that is not set. A port that is not written is the usual one of the scheme.

### Limits

- A key in an environment variable can be read by every program that the MCP client starts with the same environment. A key in the settings of oMLX can be read by every program of the user.
- An SSH forward to another machine that uses the very port of oMLX on this machine cannot be told apart from it. Without `OMLX_TOKEN`, the other oMLX then gets the key of this one.
- oMLX refuses a settings file with a wrong value in some other entry and then uses its defaults. This server does not check the other entries.
- The key is read when the server starts. After a change in oMLX the server has to be started again.
- The server does not check before the first request whether oMLX needs a key.

## Requirements

### Requirement: The key goes only to the configured address

When there is a key, the server SHALL send it as `Authorization: Bearer <key>` with every request to the configured address. There is one exception: when the configured address uses `http` and its host is not this machine, the server SHALL NOT send the key, nor anything else (see "Nothing is sent unencrypted in place of the key"). When a redirect is followed to a different scheme, host or port than the configured address, the redirected request SHALL NOT carry the key. A request to an address on this machine SHALL NOT go through a proxy, also when one is set in the system. The server cannot tell whether the program at the configured address is oMLX.

#### Scenario: oMLX runs on this machine

- **WHEN** a key is set and the configured address is on this machine
- **THEN** every request carries the key

##### Example: both kinds of request carry the key

- **GIVEN** a server on 127.0.0.1 that records the requests, and the key `secret-7f3a`
- **WHEN** the models are listed and a completion is requested
- **THEN** both requests have the header `Authorization: Bearer secret-7f3a`

##### Example: no key, no header

- **GIVEN** the same server and no key
- **WHEN** a completion is requested
- **THEN** the request has no `Authorization` header

#### Scenario: oMLX runs on another machine

- **WHEN** `OMLX_ALLOW_REMOTE=1` is set and the configured address is on another machine
- **THEN** the key is sent over `https`, and over `http` nothing is sent

##### Example: where the key may go

| configured address | the key is sent |
|---|---|
| `http://127.0.0.1:8000` | yes |
| `http://localhost:8000` | yes |
| `https://gpu.lan` | yes |
| `http://gpu.lan:8000` | no |

#### Scenario: The server answers with a redirect

- **WHEN** a redirect is followed
- **THEN** the redirected request carries the key only when its scheme, host and port are those of the configured address

##### Example: another port on this machine

- **GIVEN** a server on 127.0.0.1 that answers with a redirect to a second server on another port of 127.0.0.1, and a key
- **WHEN** a completion is requested
- **THEN** the second server receives the request without an `Authorization` header

##### Example: the same address

- **GIVEN** a server on 127.0.0.1 that answers the first request with a redirect to another path on itself, and a key
- **WHEN** a completion is requested
- **THEN** both requests have the header with the key


<!-- @trace
source: idd-66-no-text-when-key-held-back
updated: 2027-01-01
code:
  - Tests/OmlxConnectorMCPTests/LoopbackGateTests.swift
  - Tests/OmlxConnectorMCPTests/RedirectGateTests.swift
  - Sources/OmlxConnectorMCP/OmlxClient.swift
-->

---

#### Scenario: A proxy is set in the system

- **WHEN** the configured address is on this machine
- **THEN** the server connects to it directly

##### Example: the settings of a connection

- **GIVEN** the configured address `http://127.0.0.1:8000`
- **WHEN** the connection is set up
- **THEN** its list of proxies is empty, and not the one of the system

---
### Requirement: A refused request says what to do

When oMLX answers with status 401, the server SHALL report one of three causes and what to do about it, and SHALL NOT repeat the text of the server:

- there is no key: the message says to set `OMLX_TOKEN` to the API key of oMLX. When the configured address is on this machine, it adds that a restart can be enough, because the key of oMLX is read at the start, and that the user can let oMLX skip the check for programs on this machine; otherwise, that the key goes to another machine only over `https`;
- the key was sent: the message says that oMLX refused it and where the key comes from. For `OMLX_TOKEN` it says to set it to an API key of oMLX. For the settings of oMLX it says to restart the server after a change of the key, or to set `OMLX_TOKEN` when the address leads to another oMLX;
- there is a key, but it was held back because the request was redirected to another address: the message says so.

#### Scenario: oMLX answers with 401

- **WHEN** oMLX answers a request with status 401
- **THEN** the error names the cause, and `OMLX_TOKEN` or the settings of oMLX as the place of the key

##### Example: no key is set

- **GIVEN** a server that answers with 401, and no key
- **WHEN** the models are listed
- **THEN** the error says that the server requires an API key and to set `OMLX_TOKEN`

##### Example: the key is wrong

- **GIVEN** a server that answers with 401, and the key `secret-7f3a`
- **WHEN** the models are listed
- **THEN** the error says that the server refused the key in `OMLX_TOKEN`

##### Example: the key of oMLX is wrong

- **GIVEN** settings of oMLX with the port of a server that answers with 401 and a key, and no `OMLX_TOKEN`
- **WHEN** the program is started with `--ping`
- **THEN** the error says that the server refused the key from the settings of oMLX

##### Example: the redirect target wants a key

- **GIVEN** a server that answers with a redirect to a second server on another port, which answers with 401, and a key
- **WHEN** the models are listed
- **THEN** the error says that `OMLX_TOKEN` was not sent, because the request was redirected to another address

##### Example: no key for another machine

- **GIVEN** a configured address on a host that is not this machine, a server there that answers with 401, and no key
- **WHEN** the models are listed
- **THEN** the error says to set `OMLX_TOKEN` and that the key goes to another machine only over `https`, and does not say that oMLX can skip the check

---
### Requirement: Messages do not contain the key

No error message of the server SHALL contain the key, also when the answer of oMLX repeats it as it is, as JSON writes it (also with any character as `\u0041`), or with control characters in it, written out or not. An error that names the target of a redirect SHALL show only its scheme, host and port. A 401 message, and one that says that nothing was sent, SHALL show only the scheme, host and port of the configured address, and so no password in it. When the server names the address of oMLX, in an error, in `--ping` or in the line that it writes when it starts, it SHALL show the scheme, the host and the port and nothing else.

#### Scenario: oMLX repeats the key in an error

- **WHEN** oMLX answers with an error whose text contains the key
- **THEN** the message shows `[API key]` in its place

##### Example: an error that repeats the header

- **GIVEN** a server that answers with status 500 and the text `bad header: Bearer secret-7f3a`, and the key `secret-7f3a`
- **WHEN** the models are listed
- **THEN** the error contains `bad header: Bearer [API key]` and does not contain `secret-7f3a`

##### Example: other spellings of the key

- **GIVEN** a key with a quotation mark, a backslash and a slash in it
- **WHEN** an error of oMLX has that key with a control character inside, as raw JSON with the characters escaped, or followed by a combining mark
- **THEN** the message shows `[API key]` in its place

##### Example: a redirect that repeats the key

- **GIVEN** a server that redirects to `http://u:p@sso.example:81/in?t=` followed by the key
- **WHEN** the models are listed
- **THEN** the error names `http://sso.example:81`, and contains neither the key, nor `u:p`, nor `/in`

##### Example: a password in the address

- **GIVEN** the configured address `http://user:pass@127.0.0.1`, and a server there that answers with 401
- **WHEN** the models are listed, with and without a key
- **THEN** the error names `http://127.0.0.1` with the port, and does not contain `pass@`; the same holds for a host that is not this machine, with a key

##### Example: a server that is not there

- **GIVEN** the configured address `http://user:secret@127.0.0.1:1/v1`, and no server there
- **WHEN** a request fails
- **THEN** the error names `http://127.0.0.1:1` and not the password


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
### Requirement: Nothing is sent unencrypted in place of the key

When there is a key, the configured address uses `http` and its host is not this machine, the server SHALL stop every call before it sends a request. The message SHALL say that nothing was sent and why, name `OMLX_TOKEN`, say that the text would be unencrypted without the key as well, and name `https` and an SSH forward as the ways to go on. When there is no key, the server SHALL send the request as `OMLX_ALLOW_REMOTE=1` permits.

When the configured address uses `https` and its host is not this machine, the server SHALL NOT follow a redirect to an address that does not use `https`. The message SHALL say that the redirect led to an address without `https` and that `https` has to stay in `OMLX_BASE_URL`, also for a call with a file.

When the configured address is on another machine, the server SHALL NOT follow a redirect to this machine: in the answer of another machine such an address means that machine, and a proxy that is set in the system could carry the request elsewhere.

#### Scenario: The key would travel unencrypted

- **WHEN** there is a key, and the configured address uses `http` on another machine
- **THEN** no request leaves this machine, and the error says so

##### Example: no request leaves

- **GIVEN** a configured address with `http` on a host that is not this machine, a server there that records the requests, and the key `secret-7f3a`
- **WHEN** the models are listed and a completion is requested
- **THEN** the server has received no request, and both errors contain `Nothing was sent`, `OMLX_TOKEN`, `https` and `SSH forward`, and not the key

##### Example: there is no key

- **GIVEN** the same address and server, and no key
- **WHEN** a completion is requested
- **THEN** the server receives one request

##### Example: the program stops the call

- **GIVEN** `OMLX_BASE_URL` is `http://gpu.invalid:8000`, `OMLX_ALLOW_REMOTE` is `1` and `OMLX_TOKEN` is `secret-7f3a`
- **WHEN** the program is started with `--ping`
- **THEN** it ends with exit status 1, and its message contains `Nothing was sent` and not the key

#### Scenario: An encrypted address redirects

- **WHEN** the configured address uses `https` and the server there answers with a redirect
- **THEN** the redirect is followed only on the same machine and with `https`

##### Example: where the redirect may lead

| configured address | target of the redirect | followed |
|---|---|---|
| `https://gpu.lan` | `https://gpu.lan/v2/x` | yes |
| `https://gpu.lan` | `https://gpu.lan:8443/x` | yes |
| `https://gpu.lan` | `http://gpu.lan/x` | no |
| `https://gpu.lan` | `http://127.0.0.1:8000/x` | no |
| `http://gpu.lan` | `https://gpu.lan/x` | yes |

##### Example: the message keeps https

- **GIVEN** the configured address `https://user:pass@gpu.lan`, and a redirect to `http://gpu.lan:8000/SERVER-TEXT`
- **WHEN** the redirect is refused
- **THEN** the message contains `without https` and `Keep https in OMLX_BASE_URL`, and neither `pass@` nor `SERVER-TEXT`

#### Scenario: Another machine redirects to this one

- **WHEN** the configured address is on another machine, and the server there answers with a redirect to `127.0.0.1`
- **THEN** the redirect is not followed

##### Example: a server here receives nothing

- **GIVEN** a server on a host that is not this machine that answers with a redirect to a second server on 127.0.0.1, and no key
- **WHEN** a completion is requested
- **THEN** the second server receives no request, and the error names its address

<!-- @trace
source: idd-66-no-text-when-key-held-back
updated: 2027-01-01
code:
  - Tests/OmlxConnectorMCPTests/LoopbackGateTests.swift
  - Tests/OmlxConnectorMCPTests/RedirectGateTests.swift
  - Sources/OmlxConnectorMCP/OmlxClient.swift
-->

---
### Requirement: The key comes from OMLX_TOKEN or from oMLX

The server SHALL read the key from `OMLX_TOKEN` when it starts. When that is not set or blank, or is the text `${user_config.api_key}`, which a host can pass on for an empty field of the bundle, it SHALL use `auth.api_key` from the settings of oMLX, but only when the configured address is the one that oMLX itself connects to with those settings: `http`, the host in `server.host` and the port in `server.port`, or `127.0.0.1` and 8000 when they name none. Of several hosts the first counts. A wildcard, `localhost`, or `https` turned on in oMLX stands for `127.0.0.1`. Any other spelling of this machine SHALL NOT get that key: another program can listen there. Settings that are missing, that cannot be used, or that the JSON parser of oMLX could read differently SHALL count as no key. When `OMLX_TOKEN` contains a character outside the visible ASCII characters (`!` to `~`), the server SHALL stop at startup with exit status 2 and a message that names `OMLX_TOKEN`. The message SHALL NOT contain the value.

#### Scenario: OMLX_TOKEN has a value

- **WHEN** `OMLX_TOKEN` is set
- **THEN** the server uses the value without the whitespace around it, and a blank value counts as not set

##### Example: whitespace and blank values

| OMLX_TOKEN | the key |
|---|---|
| not set | none of its own |
| empty | none of its own |
| two spaces and a line break | none of its own |
| `secret` | `secret` |
| a space, `secret` and a line break | `secret` |

#### Scenario: OMLX_TOKEN is not set

- **WHEN** `OMLX_TOKEN` is not set or blank
- **THEN** the server uses the key of oMLX on this machine for its own address, and for no other

##### Example: when the key of oMLX is used

| configured address | the settings of oMLX | the key |
|---|---|---|
| `http://127.0.0.1:8000` | port 8000, key `from-file` | `from-file` |
| `http://127.0.0.1:8001` | port 8000, key `from-file` | none |
| `http://localhost:8000` or `http://[::1]:8000` or `https://127.0.0.1:8000` | host `127.0.0.1`, port 8000, key `from-file` | none |
| `http://127.0.0.1:8000` | host `0.0.0.0`, key `k` | `k` |
| `http://127.0.0.1:8000` | host `192.168.0.9`, key `k` | none |
| `http://127.0.0.1:8000` | two entries for the port or the key | none |
| `https://gpu.lan:8000` | port 8000, key `from-file` | none |
| `http://127.0.0.1:8000` | no port, key `k` | `k` |
| `http://127.0.0.1:8000` | port 9000, key `k` | none |
| `http://127.0.0.1:8000` | no file, no key, an empty key, a key with a space, or not JSON | none |

##### Example: the empty field of the bundle

- **GIVEN** the bundle for Claude Desktop, whose manifest has an optional field for the key, marked as sensitive, that is passed on as `OMLX_TOKEN`
- **WHEN** `OMLX_TOKEN` is empty, blank, or `${user_config.api_key}`
- **THEN** it counts as not set

##### Example: the key reaches the request

- **GIVEN** a server on 127.0.0.1 that records the requests, settings of oMLX with its port and the key `secret-7f3a`, and no `OMLX_TOKEN`
- **WHEN** the program is started with `--ping`
- **THEN** the request has the header `Authorization: Bearer secret-7f3a`, and the output does not contain the key

#### Scenario: The value cannot be sent in a header

- **WHEN** the value has a line break, a space or a letter such as `é` inside it
- **THEN** the server does not start

##### Example: the message does not show the value

- **GIVEN** `OMLX_TOKEN` is `sec`, a line break and `ret`
- **WHEN** the key is read
- **THEN** the error message contains `OMLX_TOKEN`, and contains neither `sec` followed by a line break nor `ret`

##### Example: the program ends

- **GIVEN** `OMLX_TOKEN` is `sec`, a line break and `ret`
- **WHEN** the program is started
- **THEN** it ends with exit status 2, sends no request, and its message contains `OMLX_TOKEN` and not `ret`

#### Scenario: The program starts

- **WHEN** the program is started with a usable `OMLX_TOKEN`
- **THEN** its requests carry the key

##### Example: the variable reaches the request

- **GIVEN** a server on 127.0.0.1 that records the requests, and `OMLX_TOKEN` is `secret-7f3a`
- **WHEN** the program is started with `--ping`
- **THEN** the request has the header `Authorization: Bearer secret-7f3a`, and the output does not contain the key

<!-- @trace
source: idd-50-tool-behaviour
updated: 2027-01-02
code:
  - mcpb/manifest.json
  - Sources/OmlxConnectorMCP/OmlxClient.swift
tests:
  - Tests/OmlxConnectorMCPTests/AuthTokenTests.swift
-->
