# Changelog

Changes that users can notice, newest first. Versions up to 0.2.1 are described in the
[GitHub releases](https://github.com/PsychQuant/omlx-connector/releases).

## 0.5.0 (2027-01-02)

### Added

- `OmlxConnectorMCP --call <tool> <json>` runs one tool and prints its reply, for a check by hand.
  (#19)
- The bundle for Claude Desktop has a field for the API key of oMLX. It is needed for an oMLX on
  another Mac; for the one on this Mac it can stay empty. (#22)
- After a local tool got a file by its path, the plugin for Claude Code asks you before Claude opens
  that file or the result in the same session. Where nobody can answer, it refuses. It needs
  macOS 15, and it cannot notice every command. (#49)

### Changed

- The MCP server and `omlx-claude` need macOS 15, as oMLX itself does. Until now it was macOS 14.
  (#46)
- A path in `OMLX_BASE_URL` stops the server with a message. Until now it was dropped without a word,
  and the requests went to the wrong address. `/v1` is still accepted, because it is what other
  programs want there. (#31)
- The message about a host that is not this machine, in both programs, points to an SSH forward first
  and says what `OMLX_ALLOW_REMOTE=1` leaves unencrypted. The message that no oMLX answers names the
  setting in Claude Desktop, and the forward if the port is one. (#24, #32)
- A redirect to an address that is neither `http` nor `https` is refused by this server itself, not
  only by the system. (#36)
- When neither the call nor `OMLX_MODEL` names a model, OCR, speech and hidden models are no longer
  chosen, and a model that you marked in oMLX comes before others. (#50)
- `omlx-claude` refuses a `--settings` after a `--` that Claude Code could read as the value of an
  option, because it cannot tell whether that `--settings` counts. (#61)

### Fixed

- The MCP server uses no CPU while it waits. Before, each copy looked for input every 10
  milliseconds, and every open Claude Code session has one. It now uses swift-sdk 1.0.0. (#46)
- Two long answers at the same time no longer get mixed, text that starts with `data:` is accepted,
  and a text of several megabytes is read much faster. One message can have 16 MiB. A longer one
  ends the server. (#46)
- On a macOS that is too old, the plugin says so and keeps the program that is installed. (#46)
- An error of oMLX without any text says so, and one that is not UTF-8 is shown as far as it can be
  read. (#37)
- When the system reports neither an answer nor an error to a request, that call fails. Before, it
  ended the whole server. (#57)
- The API key is also replaced in an error that writes its characters as `\u0041`, writes a control
  character inside it, or puts an accent right after it. (#51)
- `local_classify` gives no category when the model denies it, as in "Not a question, these are
  complaints", `不是` for the category `是`, or `スパムではない`. (#55, #56)
- When writing a result fails, the error says that the file is empty only when that is known, another
  file at that path is never removed, and a call that is cancelled at the very end leaves no file.
  (#53)
- A damaged version file in `~/bin` no longer ends the updates of a program: the program is asked for
  its version instead. (#59)
- `omlx-claude` no longer puts the API key on a command line, where every user of the Mac can read
  it. With `--api-key` it is there because you put it there; use `OMLX_TOKEN`. (#8)
- With the key in `OMLX_TOKEN` only, `omlx-claude` works without `--model`, and Claude Code knows
  the context window of the model. (#64)
- `-v`, `--version`, `-h` and `--help` after a `--` go to Claude Code. (#58)
- Two safe combinations of managed settings and a `--settings` of your own are accepted. (#60)

## 0.4.2 (2027-01-02)

### Added

- The MCP server finds the API key of an oMLX on this Mac by itself: when `OMLX_TOKEN` is not set,
  it reads the key from the settings of oMLX, for the address in those settings only. `OMLX_TOKEN`
  still wins. If that port is an SSH forward to another Mac, set `OMLX_TOKEN`: without it, the other
  Mac now gets the key of this one. (#76)

### Changed

- A message that names the address of oMLX leaves out the user, the password and the path. (#48)
- The model name in a reply is the one that was asked for or one that oMLX lists. (#48)

### Fixed

- A call with file paths that is cancelled before its file is complete leaves no file. (#48)
- When `omlx-claude` refuses a host, a port or `OMLX_URL`, it repeats the value only when it looks
  like a host name, an IP address or a number, because it could hold a password. It names the
  setting instead. For `password@host` it no longer advises `OMLX_ALLOW_REMOTE=1`. The same goes
  for the host of an `ANTHROPIC_BASE_URL` in settings that you pass or that are managed. (#75)

## 0.4.1 (2027-01-01)

### Changed

- The README says how to use an oMLX on another Mac you own, over an SSH forward. (#23)
- The descriptions of the tools no longer say that the model runs on this machine: with such a
  forward it does not. (#26)

### Fixed

- With `OMLX_ALLOW_REMOTE=1`, an `http` address on another machine and a key in `OMLX_TOKEN`, the
  MCP server held the key back but still sent the text, unencrypted. Now it sends nothing and says
  why. This also stops a setup that worked until now: an oMLX there that does not check the key.
  Use `https`, or an SSH forward. (#66)
- With an oMLX on another machine, a redirect is followed only to the same machine, and not from
  `https` to `http`. Before, such a redirect could send the text again, unencrypted, and one to
  `127.0.0.1` could go through a proxy to a third machine. (#66)
- `OMLX_BASE_URL` has to start with `http://` or `https://`. Another beginning stops the server at
  its start, with a message that says so. (#66)

## 0.4.0 (2027-01-01)

### Added

- `omlx-claude`: run Claude Code itself on a local model. It starts `omlx launch claude` and keeps
  your own Claude Code settings from sending the session somewhere else. The plugin installs it
  at the start of a session. A `--settings` of your own has to set the keys that decide where the
  session goes, and may hold little else; the command says what is missing or has to move.
  Checked against oMLX 0.8.10.dev2. (#2, #10, #11)
- The MCP server can send an API key to oMLX. Set `OMLX_TOKEN` to the key. The key goes only to the
  address in `OMLX_BASE_URL`, and to another machine only over `https`. Claude Desktop has no
  field for it yet. (#21)
- `local_summarize`, `local_rewrite`, `local_classify` and `local_complete` accept the path of
  a text file (`input_path`) and of a new file for the result (`output_path`). The reply then
  holds nothing of the content, so a cloud model that calls the tools does not see it. The new
  file cannot be hidden or in `~/Library`, except in a cloud folder there. (#47)

### Changed

- An address that could be read in two ways, such as `0127.0.0.1` or `127.1`, is refused even with
  `OMLX_ALLOW_REMOTE=1`, and the message says how to write it. (#20)
- `local_classify` matches a label only as a whole word, so a reply such as "I cannot say" no longer
  counts as the label "no". A reply that names two of your labels is `matched: false`, where the
  first one used to win. The `model` field of every tool reports the model that answered. (#1)
- `bin/claude-local` only forwards to `omlx-claude` now, and is removed in 0.5.0. So it needs
  `omlx-claude` to be installed, an `OMLX_URL` on another machine needs `OMLX_ALLOW_REMOTE=1`,
  `https` or a path in `OMLX_URL` is refused, and auto mode is off. (#2)
- The descriptions no longer say that text passed to the tools stays on this machine. The cloud
  model that makes the call has already seen it. **If you used the tools for confidential text,
  that text was sent to the model that you talk to.** Use the file paths for it from now on. (#47)
- The four tools are no longer marked as read-only, because they can create a file. (#47)

### Fixed

- The address check reads the host as it is written in the URL, so percent-encoded and bracketed
  forms of `127.0.0.1` are refused like the other unclear spellings. (#35)
- When oMLX requires an API key, the error now says whether the key is missing, wrong or was
  held back, and what to do. Before, it was "oMLX returned HTTP 401: API key required". (#21)
- Requests to this machine never use a proxy, also not one from an automatic proxy
  configuration. (#21)
- When oMLX takes longer than the time limit, the error says so. Before, it said that no server
  responds. (#47)

## 0.3.1 (2026-12-26)

If you use macOS 14 or 15, update from 0.3.0 to this version.

### Fixed

- 0.3.0 stopped as soon as it started on macOS 15, because it needs a library that only macOS 26
  and later have. macOS 14 does not have that library either, but was not tested. The library is
  now optional, as it was in 0.2.1. (#41)

## 0.3.0 (2026-12-25)

Updating is recommended. Every earlier version (0.1.0, 0.2.0 and 0.2.1) has both flaws listed
under Security.

### Added

- Claude Desktop bundle: a setting for the oMLX base URL, for an oMLX on another local
  port, such as an SSH forward. An empty setting means the default,
  `http://127.0.0.1:8000`. With an SSH forward, the text goes to the machine at the other
  end. (#25)

### Changed

- `OMLX_ALLOW_REMOTE=1` covers only the machine named in `OMLX_BASE_URL`. If that machine
  answers with a redirect, the redirect is followed to the same host or to this Mac, and
  refused to any other host. Before, it was followed anywhere. (#25)
- Short or padded forms such as `127.1` and `127.000.000.001` no longer count as this Mac, so
  they are refused by default. Write four numbers without leading zeros, for example
  `127.0.0.1`. (#25)
- An empty or blank `OMLX_BASE_URL` means the default. Before, it stopped the server at
  startup. Spaces and line breaks around the value are ignored. (#25)

### Security

- Names that only start with `127.`, such as `127.evil.example`, passed the loopback check,
  so text was sent there if `OMLX_BASE_URL` named one. They are now refused unless
  `OMLX_ALLOW_REMOTE=1` is set. (#25)
- A redirect from the configured server could send the whole prompt to another host. Now a
  redirect is refused unless it leads to the configured host or to this Mac. (#25)

### Not tested

- This version was tested only against fake servers on `127.0.0.1`, not against a running
  oMLX.
- The new Claude Desktop setting has not been looked at in Claude Desktop itself.
