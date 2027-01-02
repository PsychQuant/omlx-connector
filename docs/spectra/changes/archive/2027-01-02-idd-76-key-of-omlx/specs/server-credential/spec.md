## ADDED Requirements

### Requirement: The key comes from OMLX_TOKEN or from oMLX

The server SHALL read the key from `OMLX_TOKEN` when it starts. When that is not set or blank, it SHALL use `auth.api_key` from the settings of oMLX, but only when the configured address is the one that oMLX itself connects to with those settings: `http`, the host in `server.host` and the port in `server.port`, or `127.0.0.1` and 8000 when they name none. Of several hosts the first counts. A wildcard, `localhost`, or `https` turned on in oMLX stands for `127.0.0.1`. Any other spelling of this machine SHALL NOT get that key: another program can listen there. Settings that are missing, that cannot be used, or that the JSON parser of oMLX could read differently SHALL count as no key. When `OMLX_TOKEN` contains a character outside the visible ASCII characters (`!` to `~`), the server SHALL stop at startup with exit status 2 and a message that names `OMLX_TOKEN`. The message SHALL NOT contain the value.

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

---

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

## MODIFIED Requirements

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

No error message of the server SHALL contain the key, also when the answer of oMLX repeats it as it is, as JSON writes it, or with control characters in it. An error that names the target of a redirect SHALL show only its scheme, host and port. A 401 message, and one that says that nothing was sent, SHALL show only the scheme, host and port of the configured address, and so no password in it. When the server names the address of oMLX, in an error, in `--ping` or in the line that it writes when it starts, it SHALL show the scheme, the host and the port and nothing else.

#### Scenario: oMLX repeats the key in an error

- **WHEN** oMLX answers with an error whose text contains the key
- **THEN** the message shows `[API key]` in its place

##### Example: an error that repeats the header

- **GIVEN** a server that answers with status 500 and the text `bad header: Bearer secret-7f3a`, and the key `secret-7f3a`
- **WHEN** the models are listed
- **THEN** the error contains `bad header: Bearer [API key]` and does not contain `secret-7f3a`

##### Example: other spellings of the key

- **GIVEN** a key with a quotation mark, a backslash and a slash in it
- **WHEN** an error of oMLX has that key with a control character inside, or as raw JSON with the characters escaped
- **THEN** the message shows `[API key]` in its place

##### Example: a redirect that repeats the key

- **GIVEN** a server that redirects to `http://u:p@sso.example:81/in?t=` followed by the key
- **WHEN** the models are listed
- **THEN** the error names `http://sso.example:81`, and contains neither the key, nor `u:p`, nor `/in`

##### Example: a password in the address

- **GIVEN** the configured address `http://user:pass@127.0.0.1`, and a server there that answers with 401
- **WHEN** the models are listed, with and without a key
- **THEN** the error names `http://127.0.0.1` with the port, and does not contain `pass@`; the same holds for a host that is not this machine, with a key

## REMOVED Requirements

### Requirement: The key comes from OMLX_TOKEN

**Reason**: the key can now come from the settings of oMLX too. The new requirement has everything that this one said.

**Migration**: none. `OMLX_TOKEN` still wins.
