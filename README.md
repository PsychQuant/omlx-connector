# omlx-connector

Connects [oMLX](https://github.com/jundot/omlx) to Claude Code, Codex and other MCP clients,
so that content which must not leave your machine never reaches a cloud API. One install, two
ways to use it: as the agent, or as a tool that the agent hands a file to.

```bash
omlx-claude --model <model-id>   # the local model answers you
```
```
local_summarize, local_rewrite, local_classify, …   # Claude answers, and hands over
                                                    # what must stay local
```

## Two ways to use a local model

The question that separates them is **who answers you**.

| | **Usage 1** | **Usage 2** |
|---|---|---|
| How you start it | `omlx-claude` | the MCP server's five tools |
| **Who answers you** | **the local model** | **Claude** |
| The local model is | the agent itself | a tool the agent calls |
| Claude involved? | no | yes |
| Works offline | yes, when oMLX runs on this Mac | no (the agent still needs the network) |
| What you give up | frontier-model reasoning | nothing, except latency on the delegated part |

Both arrive together. Installing the plugin puts `omlx-claude` on your `PATH` and
registers the MCP server; you do not choose between them at install time.

**Usage 1 — the local model is the agent.** Claude Code becomes an interface to
Qwen (or whatever you loaded). Nothing you type reaches Anthropic. Everything runs
at the local model's ability, which is the real cost: see
[Choosing a model](#choosing-a-model) for two failure modes that are easy to miss.

**Usage 2 — Claude answers, and hands over what must stay local.** This is what the
MCP server does. You keep frontier-model reasoning for the work that benefits from
it, and hand the files that it must not read to oMLX. Hand over the path, not the text:
see [What stays on your machine](#what-stays-on-your-machine).

```
Usage 1                          Usage 2
                                 Claude Code  (cloud model)
Claude Code  ──▶  oMLX                 │  MCP tool call: two file paths
   (the CLI)      (answers you)        ▼
                                  omlx-connector ──▶ oMLX
                                       │
                                       └─ reads the file, writes the result
```

The motivating case for usage 2: material you are contractually or ethically barred
from sending to a third party — recordings and transcripts of other people,
unpublished research, student or client records — but which still needs summarizing,
cleaning up, or sorting. Usage 1 would also keep it local, but at the price of doing
*all* your work on the smaller model.

### What `omlx-claude` does that `omlx launch claude` does not

`omlx launch claude` is oMLX's own command, and `omlx-claude` **execs into it** —
this is a layer on top, not a replacement. oMLX's integration carries knowledge that
keeps moving (tier mapping, the auto-compact denominator, the LSP prefix-cache
footgun, the telemetry trade-off), and reimplementing that here would fork it and
then let it rot.

What the layer adds:

- **A settings override that survives your own settings.** The launcher passes its
  configuration as environment variables, but Claude Code ranks a settings-file
  `env` block above inherited environment. If your `~/.claude/settings.json` sets
  `ANTHROPIC_BASE_URL` — any gateway, proxy, or rate-limiting plugin does — the
  launcher's value is silently overridden, requests leave for whatever that points
  at, and you get `401 Invalid bearer token` while the oMLX log shows nothing
  arrived ([jundot/omlx#2715](https://github.com/jundot/omlx/issues/2715)).
  `omlx-claude` re-asserts those keys through `--settings`, a CLI argument, which
  outranks the user, project and local settings files and applies to that launch only.
  **One scope still beats it:** managed (MDM/policy)
  settings outrank command-line arguments, and cannot be overridden. Those files are read
  separately from every other scope: a policy `ANTHROPIC_BASE_URL` off this machine, a
  cloud provider switch turned on, a `no_proxy` without the server's address, a
  `policyHelper`, or a policy file that cannot be read the way Claude Code reads it makes the
  launch refuse. Of the other policy keys, those that change what this launch or oMLX sets are
  named at launch. The rest are not, including telemetry that exports the conversation.
- **The key stays off the command line,** where every user of the Mac could read it. The settings of
  the launch are in a file in `~/Library/Caches/omlx-claude`, for your account only. It goes away after
  the session, or at a later launch when something still used it then. A background session uses it
  until you delete that session (`claude rm`). This holds for `OMLX_TOKEN`; what you type after `--api-key` is
  on the command line.
- **Your own settings are still Claude Code's to change.** This command changes none of them, but
  `/model` and `/config` in the session save your choice for your other sessions too
  ([#12](https://github.com/PsychQuant/omlx-connector/issues/12)). In the list of `/model`, press `s`
  instead of Enter to change the model for this session only.
- **Auto mode off, because the premise changed.** Auto mode is Claude Code's built-in
  starting mode on Pro, Max and Team plans (Claude Code 2.1.228 and later; 2.1.233 on native
  Windows), and in it a classifier reviews each action instead of you — a trade calibrated
  for a hosted model doing the acting. Swapping in a local model is what this command is
  *for*, so the launch asserts `disableAutoMode` and the session starts in Manual, with
  `auto` absent from the Shift+Tab cycle. That assertion is what does it: observed with
  Claude Code 2.1.300 and oMLX 0.7.0 (October 2026), the same session without it starts in auto. Pass
  `--permission-mode auto` and you are told it was overridden rather than left to find
  out. `OMLX_ALLOW_AUTO_MODE=1` — exactly `1` — keeps auto mode. Note the claim's size:
  the launch *asserts* auto mode off. Managed policy outranks `--settings`, and a
  `--settings` of your own replaces ours ([#10](https://github.com/PsychQuant/omlx-connector/issues/10)).
- **Your own `--settings` has to be complete.** Next to `env` it may hold only what this launch
  sets itself, such as `disableAutoMode`, and it has to set the
  address, each cloud provider switch to `"0"`, and `NO_PROXY` and `no_proxy` with the server's
  address. Otherwise the launch refuses and prints what is missing. Put other settings in your
  user or project settings.
- **More than the endpoint.** `API_TIMEOUT_MS` is in the override too, and it is not
  decoration: the launcher sets it to 3,000,000 because a cold model load alone can
  outlast a normal timeout, and a settings file that shadows it aborts inference
  mid-generation.
- **Honesty about what it cannot cover.** Some of what the launcher sets depends on
  which model oMLX ends up serving — the tier defaults, the context window. Those
  cannot be re-asserted from outside without reimplementing oMLX's model selection,
  so instead the command *names* them when your settings would shadow them. A
  warning beats silence about a key nobody controls.
- **A preflight against the right address.** `--host` and `--port` are read (not
  consumed — they still belong to oMLX) so that the reachability check probes the
  server the launcher is about to use.
- **An expiry notice.** It records the oMLX version this workaround was last read
  against and says so when yours is newer, so "upstream may have fixed this" is
  something the tool tells you rather than something you have to remember.

**What it does not do:** bound your context window.
[#2716](https://github.com/jundot/omlx/issues/2716) remains unfixed here. The launch
sets `CLAUDE_CODE_DISABLE_1M_CONTEXT`, but Claude Code honours that only for model ids
it recognizes, and an oMLX-served id never is — it prints a warning saying as much at
startup. Tracked as [#6](https://github.com/PsychQuant/omlx-connector/issues/6).

**Is it still needed?** Yes, as of oMLX 0.8.10.dev2. Both upstream issues were closed on
2026-11-02 by a bot, for having no activity, and neither was fixed: `omlx launch claude` still
passes its configuration as environment variables.

## What stays on your machine

Claude, Codex and the others are cloud models. What they read, what they write into a tool
call and what a tool replies has been sent to their provider. So it matters how a text gets
to the tools:

| | Call | Who sees the text |
|---|---|---|
| **File** | `input_path` and `output_path` | the local model |
| **Text** | `text`, or `prompt` | the cloud model, then the local model |

With a file, the server reads the text, sends it to oMLX and writes the result to a new file
that only you can read. The reply holds the name of the task, the two paths, the size of the input,
the model, the time, whether the result was cut off, a fixed note, and for `local_classify` whether
the answer was one of your categories. It holds no text, no category and no quote from an error.
**You open the result, not the agent.**

The new file cannot be hidden, in a hidden folder or in `~/Library` (cloud folders there are
fine), because programs take settings from such files. On a disk without access rights, such as
exFAT, or one that was mounted to ignore ownership, others who use the disk can read the file. A
cloud folder that you share passes it on to the others. `local_classify` writes JSON with the
category, the answer of the model, the model and the time in it; the other tools write the plain result.

What this does not do:

- It does not lock the files. In Claude Code, the plugin asks you before Claude opens the input or the
  output of a file call in the same session, or shows it with a command such as `cat` or a search of
  the whole folder. Where nobody can answer, it refuses. After you have let Claude read a file, it does
  not ask again for that file. This notices a mistake and is no barrier: a command can read a file in
  ways that the plugin does not know, and a copy is another file. It needs macOS 15, and it keeps the
  paths of these files, for your account only, for 30 days. Codex, Claude Desktop and others have only
  the instructions of the tools.
- It does not take back a text that is already in the conversation.
- It does not know where a port leads. If you use
  [an oMLX on another Mac](#using-an-omlx-on-another-mac-you-own), the text goes to that Mac.
- It is not a way to give the agent less access. The tools read any file that you can read,
  also one that Claude Code is set to refuse. An agent could have a copy written and read
  that. It can also have a new file written, with text that it asked the model for. Allow
  these tools with this in mind. If you allowed them for good in version 0.3.1 or earlier,
  look at that again: they could not write files then.

The input has to be plain UTF-8 text of at most 10 MB. The whole text goes to the model in one
request, so a long one can fail or be cut off.

## The loopback guarantee

**Both** entry points refuse to send anything to a non-loopback host.

```
$ OMLX_BASE_URL=https://api.example.com OmlxConnectorMCP --ping
OmlxConnectorMCP: Refusing to send content to non-loopback host 'api.example.com'.
This server exists so that content stays on this machine. If 'api.example.com' is a
machine you own, forward a port of this machine to it over SSH and use that address: [...]

$ OMLX_URL=http://api.example.com:8000 omlx-claude
omlx-claude: Refusing to run a session against non-loopback host 'api.example.com' (http://api.example.com:8000).
This command exists so that content stays on this machine, and the
address resolved here is asserted into ANTHROPIC_BASE_URL above every
settings file you write — so the whole session, and the API token, would
go there.
[...]
```

This is enforced in code rather than promised in documentation, because a privacy
property that depends on nobody mis-editing a config file is not a privacy property.
Only plain spellings count as this machine: `127.0.0.1` (or another 127.x.x.x address
written as four plain decimal numbers), `localhost` and `[::1]`. So `127.example.com`,
`0127.0.0.1` and `127.1` are refused, and a redirect from the server to a refused host is
not followed.

For an oMLX on another Mac you own, use an SSH forward: see
[Using an oMLX on another Mac you own](#using-an-omlx-on-another-mac-you-own). The check then
passes, because the forward has an address on this machine, and **the text still goes to the
other Mac**. `OMLX_ALLOW_REMOTE=1` is the other way, and requires a deliberate act to enable. It
sends to an address on the network, and that section says what it costs.

For the MCP server the setting covers only the host you name in `OMLX_BASE_URL`: a redirect from
that host is followed only to the same host, and not from `https` to `http`. For
`omlx-claude` it covers whichever host that command finds: `--host`, `OMLX_URL`, `OMLX_HOST`, or
the one in the oMLX settings. Look at those before you set it.

The two commands share **one** implementation of this, `LoopbackPolicy` in
`OmlxConnectorCore`. `omlx-claude` once shipped without any loopback check, and a second copy
of a rule like this is one copy plus a future difference. An address in another spelling is
refused even with `OMLX_ALLOW_REMOTE=1`: the setting means "the machine I named is mine", and
such an address can name two machines.

## Requirements

- macOS 15+, Apple silicon (oMLX needs the same)
- [oMLX](https://github.com/jundot/omlx) running, with at least one model: on this Mac, or on
  [another Mac you own](#using-an-omlx-on-another-mac-you-own)
- Swift 6.2.3+ to build from source

## Install

### Claude Code (recommended)

```bash
claude plugin marketplace add PsychQuant/omlx-connector
claude plugin install omlx-connector@omlx-connector
```

The plugin fetches the signed binary on first use and keeps it pinned to the
plugin's version. Restart Claude Code afterwards so the server loads.

### Claude Desktop

Download `omlx-connector-<version>.mcpb` from
[Releases](https://github.com/PsychQuant/omlx-connector/releases/latest) and open it.
The bundle carries the signed binary, so there is nothing else to install.
The first field of its settings is **oMLX base URL** (default `http://127.0.0.1:8000`),
passed to the server as `OMLX_BASE_URL`: set it when oMLX listens on another port. Include the `http://`; a value without a scheme stops the
server at startup. An empty field means the default, and the loopback rule above
still applies to whatever is entered. With an SSH forward, the text goes to the
machine at the other end of it (see [PRIVACY.md](mcpb/PRIVACY.md)), and if that oMLX has a key,
enter that key in the second field, **oMLX API key**. Claude Desktop stores it as a secret. For the
oMLX on this Mac the field can stay empty.

### Manual

The release binary is signed with a Developer ID and notarized by Apple, so it runs
without a Gatekeeper prompt.

```bash
curl -sL https://github.com/PsychQuant/omlx-connector/releases/latest/download/OmlxConnectorMCP \
  -o ~/bin/OmlxConnectorMCP
chmod +x ~/bin/OmlxConnectorMCP
OmlxConnectorMCP --ping
```

Expected output:

```
OmlxConnectorMCP 0.1.0
server:  http://127.0.0.1:8000 — reachable
models:  41 available
loaded:  none (first call will pay a cold start)
```

Then register it:

```bash
claude mcp add omlx -- ~/bin/OmlxConnectorMCP
```

### Codex

In `~/.codex/config.toml`:

```toml
[mcp_servers.omlx]
command = "/Users/you/bin/OmlxConnectorMCP"
args = []
```

The same server serves both clients; nothing extra is needed for Codex.

### From source

```bash
git clone https://github.com/PsychQuant/omlx-connector.git
cd omlx-connector
make install     # builds and ad-hoc signs into ~/bin
make test
```

GitHub runs `make test` on a Mac for every pull request and every change of `main`, unless it changes
only documents in the top folder, in `mcpb/` or in `docs/`.

### Usage 1 — running the agent itself on a local model

```bash
omlx-claude --model <model-id>
```

Where it comes from depends on how you installed:

| Install route | Gets `omlx-claude`? |
|---|---|
| Plugin (marketplace) | **Yes** — a session-start hook keeps `~/bin/omlx-claude` current |
| From a clone | `make install-omlx-claude` |
| Release asset | download `omlx-claude`, `chmod +x`, put it on your `PATH` |
| `.mcpb` bundle (Claude Desktop) | **No** — see below |

**The `.mcpb` bundle ships the MCP server only.** Claude Desktop has no terminal for
a command to be typed into, so a launcher inside the bundle would be weight nobody
could reach. If you installed that way and are looking for `omlx-claude`, nothing is
broken — take it from the release assets instead.

`~/bin` must be on your `PATH` for the command to be found. When the plugin has just
installed the command, it tells you if it is not.

> `bin/claude-local` is the former name of this command. It still forwards, prints a
> deprecation notice, and **is removed in 0.5.0**.

The model must have a context window of **at least 48K** — Claude Code refuses
smaller ones outright, which rules out some otherwise capable models (`Qwen3-32B` is
40,960 and cannot be used). Run `local_models`, or check `max_context_window` at
`/v1/models/status`, before picking.

**Do not name a local model `claude-…`.** oMLX passes the advertised window through
`CLAUDE_CODE_MAX_CONTEXT_TOKENS`, and oMLX's own source marks the exception as confirmed
live: that variable is *ignored* for model ids which canonicalize to `claude-*`, because
Claude Code trusts its built-in window for those instead. The auto-compact denominator
(`CLAUDE_CODE_AUTO_COMPACT_WINDOW`) still carries the advertised value, so the two scales
stop agreeing — and nothing reports it. The avoidance is entirely in your hands: pick a
model id that does not begin with `claude-`.

## Tools

| Tool | Purpose |
|---|---|
| `local_summarize` | Summarize, with a sentence budget and optional focus |
| `local_rewrite` | Rewrite per an instruction — ASR cleanup, tone, formatting |
| `local_classify` | Assign text to one of a set of categories |
| `local_complete` | Arbitrary prompt; the escape hatch |
| `local_models` | List available models, context windows, and what is loaded |

The first four take the text itself, or `input_path` and `output_path`: see
[What stays on your machine](#what-stays-on-your-machine).

The Claude Code plugin also ships a `local-delegation` skill, which gives the agent a
test for deciding *when* work belongs on a local model rather than leaving it to
guess from tool names. The short version: ask whose words the text is. Someone else's
own words — a recording of them, a message they wrote, their submission or file — were
given to you for a purpose, and sending them to a third-party service is not a
decision you can make on their behalf. Your own writing, and your own summary of
theirs, carry no such constraint.

### Reasoning is off by default

Reasoning-capable models cost several times the latency for it. Measured on
Qwen3.8-27B, already loaded:

| | Latency | Output |
|---|---:|---|
| reasoning on | 6.0 s | 326 chars of thinking + 34 chars of answer |
| reasoning off | **1.7 s** | the answer, of comparable quality |

So `local_summarize` / `local_rewrite` / `local_classify` disable it, and
`local_complete` takes `thinking: true` when a task genuinely needs working-out.
When reasoning is on, the model's thinking is returned separately in a `reasoning`
field rather than mixed into the answer. A call with file paths does not return it.

One consequence worth knowing: with reasoning on, `max_tokens` must be well above
the expected answer length, or the budget is consumed by thinking and the answer is
truncated before it starts.

## Choosing a model

**Model size matters more here than for a cloud agent, because you see the raw
output.** Two failure modes show up on small models and are worth checking before
you trust a model with real work:

- **Script and register drift in CJK.** A 0.6B model asked for Traditional Chinese
  returned a mix of Traditional and Simplified within one sentence. Larger models
  (27B class) did not. If you write in Traditional Chinese, test this explicitly.
- **Shallow judgement on classification.** The same 0.6B model classified "the
  effect size was too small and it disappeared after two weeks" as *positive*.

Use `local_models` to see what is available. A model already loaded answers
immediately; a cold one pays a load first — roughly 17 s for a 15 GB 4-bit model on
Apple silicon, longer for bigger ones.

**Memory is the real constraint.** A loaded model holds its full weights in unified
memory and competes with everything else you are running. Loading a 15 GB model
while a document-conversion job was running took this machine from 17 GB free to
334 MB. If you use this alongside memory-hungry work, either pin a small model or
unload between sessions:

```bash
curl -X POST http://127.0.0.1:8000/v1/models/<model-id>/unload
```

If you set `OMLX_BASE_URL`, use that address here. If oMLX has an API key, add
`-H "Authorization: Bearer $OMLX_TOKEN"`, with the key in that variable.

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `OMLX_BASE_URL` | `http://127.0.0.1:8000` | oMLX server; empty = default. Only the scheme, host and port count: a path other than `/v1` is refused. Non-loopback refused unless `OMLX_ALLOW_REMOTE=1` |
| `OMLX_ALLOW_REMOTE` | unset | Set to `1` to permit a non-loopback host you own. An SSH forward is [usually the better way](#using-an-omlx-on-another-mac-you-own). For the MCP server it covers only the host in `OMLX_BASE_URL`: a redirect to any other host is refused |
| `OMLX_TOKEN` | unset | API key of oMLX, if it requires one. If unset, the MCP server uses the key of the oMLX on this Mac: see [oMLX with an API key](#omlx-with-an-api-key) |
| `OMLX_MODEL` | unset | Default model id. If unset, a model for text is chosen: a loaded one before others, and among equals one that you marked in oMLX as a favorite or pinned. OCR, speech and hidden models are never chosen |
| `OMLX_TIMEOUT` | `120` | Per-request timeout in seconds. Cold starts need headroom |
| `OMLX_CONNECTOR_NO_BANNER` | unset | Suppress the stderr startup line |

### oMLX with an API key

Once an API key is set in oMLX, it refuses requests without one.

**For an oMLX on this Mac there is nothing to set up.** When `OMLX_TOKEN` is not set, the MCP
server reads the key from the settings of oMLX (`~/.omlx/settings.json`) when it starts. It uses
that key only when `OMLX_BASE_URL` is the address in those settings, for example
`http://127.0.0.1:8000`. `localhost` does not count: another program can answer there. Restart the
program that starts the server after you changed the key in oMLX.

**This does not recognize oMLX itself.** Whatever listens on that address gets the key, also an
[SSH forward](#using-an-omlx-on-another-mac-you-own) to another Mac on the same port. Set
`OMLX_TOKEN` for a forward. If you start oMLX with a key from `--api-key` or `OMLX_API_KEY`, its
settings do not have that key, so set `OMLX_TOKEN` then too.

For [an oMLX on another Mac](#using-an-omlx-on-another-mac-you-own), or to use another key, put it in
`OMLX_TOKEN`, in the environment that starts the server:

- **Claude Code**: export the variable in the shell that you start `claude` from. Or put it
  under `env` in `~/.claude/settings.json`: that works however Claude Code is started, but the
  key is then in a plain text file, so do not do this if you share or publish that file.
- **Codex**: add `env = { OMLX_TOKEN = "..." }` to the server in `~/.codex/config.toml`. The
  same caution applies.
- **Claude Desktop**: enter the key in the field **oMLX API key** of the extension.

To keep the key out of files, store it in the macOS keychain once, and read it from there in
your shell profile. The first command asks for the key:

```bash
security add-generic-password -s omlx-api-key -a "$USER" -w
export OMLX_TOKEN="$(security find-generic-password -s omlx-api-key -a "$USER" -w)"
```

Everything that Claude Code starts from that shell can read the variable. `omlx-claude` reads
it too and passes the key on the command line, where other programs can see it
([#8](https://github.com/PsychQuant/omlx-connector/issues/8)). With `OMLX_ALLOW_REMOTE=1` it also
sends the key to the other machine over plain `http`, because `omlx launch` knows no other way.
Without the variable, `omlx launch` uses the key in the settings of oMLX by itself. What follows is
about the MCP server.

The key is sent only to the address in `OMLX_BASE_URL`, and requests to this machine do not use
a proxy. The server cannot tell whether the program at that address is oMLX. A redirect to another address does
not get it, and another machine gets it only over `https` or through an SSH forward. When oMLX refuses a request, the
error says whether the key is missing, wrong or was held back. With a key and an `http` address on
another machine, nothing is sent at all.

Without a key: oMLX can skip the check for programs on this machine. This is a setting in the
oMLX app (`auth.skip_api_key_verification` in its settings file). It has an effect only while
oMLX listens on this machine alone. Change it yourself and do not ask an agent to: the settings
file also holds the key.

`127.0.0.1` is the default rather than `localhost` because the latter can resolve to
`::1` first, which a server bound only to IPv4 will refuse.

## Using an oMLX on another Mac you own

The model can run on a second Mac, for example one with more memory. Call the Mac where you
work **A** and the Mac with oMLX **B**. Leave oMLX on B listening on `127.0.0.1` only, which is
its default, and bring that port to A over SSH. Both usages then work, and oMLX on B is not open
to the network.

**The text leaves A.** It travels inside the SSH connection and is processed on B. The
connector cannot see this: to it, the near end of the forward is an address on this machine. Use
it only between machines you control.

In the Claude Desktop bundle, enter the address and the key in the two fields of its settings.

### Setup

1. **On B**, set an API key in oMLX, and turn on Remote Login (System Settings, General,
   Sharing).
2. **On A**, forward the port. The last `B` is the name or address that you give to `ssh`, and the
   last `8000` is the port of oMLX on B:

   ```bash
   ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -L 127.0.0.1:8000:127.0.0.1:8000 B
   ```

   The command prints nothing and keeps running.

   If oMLX is installed on A, which `omlx-claude` needs, its app starts a server there too, usually
   on port 8000. If you do not need that server, stop it and turn off "Automatically start server
   on launch" in the app. To keep it, use `-L 127.0.0.1:8001:127.0.0.1:8000`, and 8001 in place of
   8000 in the next steps.
3. **On A**, put the key of B in `OMLX_TOKEN`, as in
   [oMLX with an API key](#omlx-with-an-api-key). If the key of an oMLX on A is in your keychain
   already, use another name than `omlx-api-key` for this one, in both commands there. Do not leave
   this step out: with port 8000, the MCP server would send the key of the oMLX on A to B.

   For the MCP tools with port 8001, also set `OMLX_BASE_URL=http://127.0.0.1:8001` in the same
   place. The tools then use B, and no longer the oMLX on A.
4. Check the MCP tools. If you want only `omlx-claude`, go on to step 5. The terminal needs what you
   set in step 3: if it is only in `~/.claude/settings.json`, export it first.

   ```bash
   OmlxConnectorMCP --ping
   ```

   Then restart Claude Code and have it call `local_models`, which must list the models of B.
5. Start `omlx-claude` with the key and the port. `OMLX_TOKEN` has to be set in this terminal as
   well:

   ```bash
   omlx-claude --host 127.0.0.1 --port 8000 --model <model on B>
   ```

`omlx-claude` needs the `omlx` command on A and on your `PATH`, but no server running there. The
command comes with the oMLX app, in `~/.omlx/bin`, or with Homebrew. Some more about it:

- Name the port even when it is 8000. Otherwise the command takes the port from the oMLX settings
  of A, and the session may run on A.
- Models for the Opus, Sonnet and Haiku tiers that are saved in the oMLX settings of A are used as
  well. If B does not have them, name others with `--opus`, `--sonnet` and `--haiku`.

### What to know

- When the forward is down, the error says to start oMLX, or that oMLX did not answer in time.
  Check the forward first. An oMLX that you start on A can take its port.
- While the forward is down, another program on A can listen on its port, and would then get the
  text and the key. The connector cannot tell the difference.
- oMLX on B keeps a cache of what it has read on its disk, governed by the oMLX settings there.
- Keep the key. Without one, or with "Disable All Authentication" or "Allow Inference Without API
  Key" turned on in oMLX, every program on A and B can use the model, and so may a web page that
  is open in a browser there. Without a key, or with the first setting, programs can take over the
  admin page too. This also holds when an error message suggests to let oMLX skip the check.

### Why not `OMLX_ALLOW_REMOTE=1`

That setting lets both commands send to an address on the network, so oMLX on B has to listen
there, and everyone on that network can reach it.

- `omlx-claude` can use only `http`. The text and the key travel unencrypted.
- The MCP server sends nothing to another machine over `http` when `OMLX_TOKEN` is set. **Without
  a key it sends the text**, unencrypted. So give it only an `https` address, with a certificate
  that A trusts.
- With `https` turned on, oMLX offers `http` only on B itself. So one oMLX cannot serve both
  commands in this way.

<details>
<summary>Keeping the forward up with a LaunchAgent</summary>

Log in to B with a key that needs no passphrase typed in, and connect once by hand, so that the
host key of B is known. Stop a forward that you started by hand. Save this on A as
`~/Library/LaunchAgents/local.omlx-forward.plist`, with the name of B in place of `B`. If you use
port 8001, change the first `8000` in the line with `-L` to `8001`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>local.omlx-forward</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/ssh</string>
    <string>-N</string>
    <string>-o</string><string>BatchMode=yes</string>
    <string>-o</string><string>ExitOnForwardFailure=yes</string>
    <string>-o</string><string>ServerAliveInterval=30</string>
    <string>-L</string><string>127.0.0.1:8000:127.0.0.1:8000</string>
    <string>B</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
</dict>
</plist>
```

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.omlx-forward.plist   # start
launchctl bootout gui/$(id -u)/local.omlx-forward                                  # stop
```

</details>

## Signing & notarization

`make install` signs ad-hoc, which is fine on the machine that built it. For
distribution:

```bash
export DEVELOPER_ID="<Developer ID certificate SHA-1>"
export NOTARY_PROFILE="<notarytool keychain profile>"
make release-signed
```

Binaries reach users through `plugin/bin/fetch-release-binary.sh`, which refuses to
install anything that does not match the published `.sha256` **and** carry a Developer ID
signature from this project's team. Both the MCP wrapper and the session-start hook
delegate to it, so there is one download path rather than two that can drift apart.

Both binaries are signed and go to Apple in a single notarization submission, so
the second one costs no extra round-trip. The script prints the exact
`gh release create` line; every asset it names is matched downstream by filename,
so leaving one out surfaces as a download error pointing nowhere useful.

## Related

Two upstream issues found while building usage 1. Both were closed as inactive, without a
fix. Only the first is worked around here; the second is merely tracked:

- [jundot/omlx#2715](https://github.com/jundot/omlx/issues/2715) — `ANTHROPIC_BASE_URL`
  set by the launcher is silently overridden by a `~/.claude/settings.json` `env`
  block, producing a 401 whose request never reaches the server
- [jundot/omlx#2716](https://github.com/jundot/omlx/issues/2716) —
  `CLAUDE_CODE_MAX_CONTEXT_TOKENS` is ignored when the model ID carries a `[1m]`
  suffix, which happens on plans where Opus is auto-upgraded to 1M context

## License

MIT
