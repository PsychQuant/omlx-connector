<!-- SPECTRA:START v1.5.0 -->

# Spectra Instructions

This project uses Spectra for Spec-Driven Development(SDD). Specs live in `docs/spectra/specs/`, change proposals in `docs/spectra/changes/`.

## Skills

Each `/spectra-*` skill carries its own trigger description; these are the groups:

- Shape and plan → `/spectra-discuss`, `/spectra-propose`
- Continue tasks for an identified change → `/spectra-apply`
- Update requirements or plans for an identified change → `/spectra-ingest`
- Quality gate → `/spectra-verify`, `/spectra-review`, `/spectra-analyze`, `/spectra-audit`, `/spectra-drift`, `/spectra-debug`
- Finish → `/spectra-archive`, `/spectra-commit`

Explicit skill invocation takes precedence. Apply existing authorization within its unchanged scope.

## Workflow

discuss? → propose → apply ⇄ ingest → verify / review → archive

- `discuss` is optional — skip if requirements are clear
- Requirements change mid-work? `ingest` → resume `apply`. When the user drafted the change in plan mode, that plan is the `ingest` source.

## Parked Changes

Changes can be parked（暫存）— temporarily moved out of `docs/spectra/changes/`. Parked changes won't appear in `spectra list` but can be found with `spectra list --parked`. To restore: `spectra unpark <name>`. The `/spectra-apply` and `/spectra-ingest` skills disclose parking and restore when the named operation is already explicitly requested; respect a known refusal, otherwise ask for missing authorization.

<!-- SPECTRA:END -->

# omlx-connector

An MCP server that lets an agent delegate text work to a local model served by
[oMLX](https://github.com/jundot/omlx), plus a wrapper for the opposite arrangement.

## The distinction that organizes this repo

Two ways to combine Claude Code with a local model. They are easy to conflate, and
conflating them leads to reasoning about one from measurements of the other. The
axis is **who answers the user**.

| | **Usage 1** | **Usage 2** |
|---|---|---|
| Entry point | `omlx launch claude` / `bin/claude-local` | the MCP server (`Sources/`) |
| Who answers | the local model | Claude |
| The local model is | the agent | a tool the agent calls |
| This repo ships | a workaround wrapper | the actual product |

**Usage 2 is what this project is.** Usage 1 belongs to oMLX; `bin/claude-local`
exists only because the official path breaks for a common configuration, and it
should be deleted once [#2715](https://github.com/jundot/omlx/issues/2715) and
[#2716](https://github.com/jundot/omlx/issues/2716) are fixed. Do not grow features
into it.

## Version consistency is enforced, and for a reason

`Sources/OmlxConnectorMCP/Version.swift` is the single source of truth. Three files
mirror it, and `scripts/build-release.sh` **fails the build** if any disagrees:

- `plugin/.claude-plugin/plugin.json`
- `.claude-plugin/marketplace.json`
- `mcpb/manifest.json`

This is not tidiness. The plugin wrapper resolves the release tag from
`plugin.json`'s version, so a mismatch sends users to a tag whose asset does not
exist — and the failure surfaces as a download error pointing nowhere useful.

The same script also checks that `AppVersion.mcpServerName` equals the mcpb
manifest's `name`. **Claude Desktop silently drops a server on that mismatch** — no
error, the tools just never appear.

## Architecture

```
main.swift          flags, config resolution, startup guards
Server.swift        tool definitions + handlers (dispatch is `internal`, tests assert coverage)
OmlxClient.swift    actor; single HTTP choke point; loopback enforcement
Translation.swift   local_translate: divides a text, translates the parts, writes the HTML
TextFile.swift      reads the input file and creates the output file of a file call
ResponseFormatting  formatJSON / error sanitization / TrustedErrorMessage
Version.swift       single source of truth
```

Conventions worth keeping:

- **Handlers return `String`**, never `CallTool.Result`. Keeps the tool logic
  testable without the MCP layer.
- **All HTTP goes through one `request()`** in `OmlxClient`. Error translation
  (notably connection-refused → an actionable message) lives there and nowhere else.
- **`formatJSON` pre-checks `isValidJSONObject`.** `JSONSerialization` raises an
  ObjC exception on a `Date`/NaN/non-string key, which Swift cannot catch — it takes
  down the process. The check is load-bearing.
- **`TrustedErrorMessage`** marks errors whose text we authored. Anything else
  (notably `URLError`) is sanitized before display; system-generated strings are not
  trusted into logs.

## What a file call may reply

The caller is a cloud model. When a tool gets `input_path` and `output_path`, its reply and
its errors must hold nothing of the content: not the result, not the reasoning, not a
category, not the text of an error from oMLX, which can quote the request. The list of reply
fields is closed, and `FileDelegationTests` fails when one is added. The spec is
`docs/spectra/specs/file-delegation/`. Do not write in a description that text passed as a
parameter stays on this machine: it does not.

## The loopback constraint

`OmlxConfig.resolveBaseURL` refuses non-loopback hosts unless `OMLX_ALLOW_REMOTE=1`.
This is the one invariant that cannot regress: the entire premise is that content
stays on the machine. Tests cover it, including that the opt-in accepts *only* `1`
(so a stray `true` does not open the door).

Two ways it was bypassed, both fixed in PR #28, are worth knowing before touching it:

- `isLoopback` was a text test (`hasPrefix("127.")`), which `127.evil.invalid` passes.
  It now accepts only canonical spellings; anything two parsers could read differently
  (`0127.13.37.42`, `127.1`) is refused. `LoopbackSpellingTests` pins both directions.
- The gate checked only the configured URL, and `URLSession` resends a 307/308 body to
  wherever `Location` points. `RedirectGate`, the session's delegate, follows a redirect
  only where `OmlxConfig.permitsRedirect` allows; `RedirectEndToEndTests` exercises it
  against real sockets. Do not create a second `URLSession` without that delegate.

The API key (`OMLX_TOKEN`) follows a stricter rule than the text: it goes only to the scheme,
host and port of `OMLX_BASE_URL`, because another port on this machine can be another program,
and to another machine only over `https`. `RedirectGate` sets or removes the header on every
redirect. No message may contain the key: text from the server goes through
`sanitizeErrorMessage(_:hiding:)`, and a URL is shown with `displayAddress`. The spec is `docs/spectra/specs/server-credential/`,
and `AuthTokenTests` covers it.

Any change touching config resolution should keep those tests passing without
weakening them.

## Build and release

```bash
make build / make test / make ping
make install                      # ad-hoc signed into ~/bin, dev only

export DEVELOPER_ID="<cert SHA-1>"
export NOTARY_PROFILE="<notarytool keychain profile>"
make release-signed               # build → sign → notarize → pack mcpb
```

arm64 only, deliberately: oMLX requires Apple silicon, so an x86_64 slice could
never reach a working server.

`minos 14.0` in the binary does not mean that it starts on macOS 14: v0.3.0 required a library
that only newer systems have, and the Mac that built it had the library (#41). Two things
guard this now. `scripts/check-release-binary.sh` runs before notarization and stops on any
required library that is not on its list; confirm that macOS 14 has a library before you add
it. The `older macOS` workflow starts the binary on macOS 15. GitHub has no macOS 14.

`scripts/build-binary.sh` makes that binary for both, so change link options there and not in
`build-release.sh`. After a change to the check, run `scripts/tests/check-release-binary.test.sh`;
it takes a few seconds and builds no Swift.

After `release-signed`, publish with the four assets it names — the bare binary
(the wrapper matches it by exact filename), its `.sha256`, the `.mcpb`, and that
bundle's `.sha256`.

## Testing notes

The suite is fast and needs neither oMLX nor any other machine; the redirect tests talk to
fake servers on 127.0.0.1, on ports the system picks. `StubClient` fakes
the `OmlxClienting` protocol. When adding a tool, add it to `defineTools()` and to
`executeToolCall`; `testEveryDeclaredToolDispatches` will catch the second if you
forget it.

What the tests do *not* cover: anything requiring a live oMLX server. Verify those
by hand with `make ping` and a real tool call before releasing.
