# Changelog

Changes that users can notice, newest first. Versions up to 0.2.1 are described in the
[GitHub releases](https://github.com/PsychQuant/omlx-connector/releases).

## Unreleased

### Added

- Claude Desktop bundle: a setting for the oMLX base URL, for an oMLX on another local
  port, such as an SSH forward. An empty setting means the default,
  `http://127.0.0.1:8000`. (#25)

### Changed

- `OMLX_ALLOW_REMOTE=1` covers only the machine named in `OMLX_BASE_URL`. If that machine
  answers with a redirect, the redirect is followed to the same host or to this Mac, and
  refused to any other host. Before, it was followed anywhere. (#25)
- Short or padded forms such as `127.1` and `127.000.000.001` no longer count as this Mac.
  Write four numbers without leading zeros, for example `127.0.0.1`. (#25)
- An empty or blank `OMLX_BASE_URL` means the default. Before, it stopped the server at
  startup. (#25)

### Security

- Names that only start with `127.`, such as `127.evil.example`, passed the loopback check
  and could receive text. They are refused. (#25)
- A redirect from the configured server could send the whole prompt to another host. Now a
  redirect is refused unless it leads to the configured host or to this Mac. (#25)
