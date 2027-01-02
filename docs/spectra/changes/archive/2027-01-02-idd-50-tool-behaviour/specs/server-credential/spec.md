## MODIFIED Requirements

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
