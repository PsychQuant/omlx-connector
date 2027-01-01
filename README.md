# omlx-connector

An MCP server that lets Claude Code, Codex, and other MCP clients delegate text work
to a model running on **your own machine** via [oMLX](https://github.com/jundot/omlx).
Give it a file, and the content never passes through the cloud model that you talk to.

## Two ways to use a local model, and which one this is

The question that separates them is **who answers you**.

| | **Usage 1** | **Usage 2** |
|---|---|---|
| How you start it | `omlx launch claude` (or `bin/claude-local`) | install the MCP server |
| **Who answers you** | **the local model** | **Claude** |
| The local model is | the agent itself | a tool the agent calls |
| Claude involved? | no | yes |
| Works offline | yes | no (the agent still needs the network) |
| What you give up | frontier-model reasoning | nothing, except latency on the delegated part |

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

### On `bin/claude-local` (usage 1)

`omlx launch claude` is oMLX's own command and is the official way to do usage 1.
`bin/claude-local` is **not official** — it is a wrapper around that same command,
here because the official path currently breaks for a common configuration:

- If your `~/.claude/settings.json` sets `ANTHROPIC_BASE_URL` (any gateway, proxy,
  or rate-limiting plugin does), it **overrides** the launcher's value, because
  Claude Code ranks a settings-file `env` block above inherited environment
  variables. Requests leave for whatever that points at and you get
  `401 Invalid bearer token` — while the oMLX log shows nothing arrived
  ([jundot/omlx#2715](https://github.com/jundot/omlx/issues/2715)).
- On plans where Opus is auto-upgraded to a 1M context window, the model ID gains a
  `[1m]` suffix, and `CLAUDE_CODE_MAX_CONTEXT_TOKENS` stops applying
  ([jundot/omlx#2716](https://github.com/jundot/omlx/issues/2716)).

The wrapper passes the same values through `--settings` — a documented Claude Code
CLI argument, which outranks user settings and applies to that launch only — and
sets `CLAUDE_CODE_DISABLE_1M_CONTEXT=1`. Your own config is never modified. **If
those two issues are fixed upstream, this file should be deleted**; it exists to
make the official path work, not to replace it.

## What stays on your machine

Claude, Codex and the others are cloud models. What they read, what they write into a tool
call and what a tool replies has been sent to their provider. So it matters how a text gets
to the tools:

| | Call | Who sees the text |
|---|---|---|
| **File** | `input_path` and `output_path` | the local model |
| **Text** | `text`, or `prompt` | the cloud model, then the local model |

With a file, the server reads the text, sends it to oMLX and writes the result to a new file
that only you can read. The reply holds the two paths, the size of the input, the model, the
time, whether the result was cut off, and for `local_classify` whether the answer was one of
your categories. It holds no text, no category and no quote from an error.
**You open the result, not the agent.**

The new file cannot be hidden, in a hidden folder or in `~/Library` (cloud folders there are
fine), because programs take settings from such files. On a disk without access rights, such as
exFAT, others who use the disk can read the file. `local_classify` writes JSON with the
category in it. `local_translate` writes an HTML page, and its reply also
[counts and lists pages](#translating-a-document). The other tools write the plain result.

What this does not do:

- It does not stop the agent from reading the files in another way. The skill in the plugin
  tells it not to; a hook that refuses it is planned
  ([#49](https://github.com/PsychQuant/omlx-connector/issues/49)).
- It does not take back a text that is already in the conversation.
- It is not a way to give the agent less access. The tools read any file that you can read,
  also one that Claude Code is set to refuse. An agent could have a copy written and read
  that. It can also have a new file written, with text that it asked the model for. Allow
  these tools with this in mind. If you allowed them for good in version 0.3.1 or earlier,
  look at that again: they could not write files then.

The input has to be plain UTF-8 text of at most 10 MB. The whole text goes to the model in one
request, so a long one can fail or be cut off. `local_translate` is the exception: it divides the text.

## The loopback guarantee

The server **refuses to send anything to a non-loopback host**:

```
$ OMLX_BASE_URL=https://api.example.com OmlxConnectorMCP --ping
OmlxConnectorMCP: Refusing to send content to non-loopback host 'api.example.com'.
This server exists so that content stays on this machine. If 'api.example.com' is a
machine you own and you intend to send content there, set OMLX_ALLOW_REMOTE=1.
```

This is enforced in code rather than promised in documentation, because a privacy
property that depends on nobody mis-editing a config file is not a privacy property.
Only plain spellings count as this machine: `127.0.0.1` (or another 127.x.x.x address
written as four plain decimal numbers), `localhost` and `[::1]`. So `127.example.com`,
`0127.0.0.1` and `127.1` are refused, and a redirect from the server to a refused host is
not followed. `OMLX_ALLOW_REMOTE=1` exists for the one legitimate exception — an oMLX
instance on another machine you own — and requires a deliberate act to enable. It covers
only the host you name in `OMLX_BASE_URL`: a redirect from that host is followed to the
same host or back to this machine, and refused to any other host.

## Requirements

- macOS 14+, Apple silicon
- [oMLX](https://github.com/jundot/omlx) running locally, with at least one model
- Swift 5.9+ to build from source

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
Its settings have one field, **oMLX base URL** (default `http://127.0.0.1:8000`),
passed to the server as `OMLX_BASE_URL`: set it when oMLX listens on another port,
such as an SSH forward. Include the `http://`; a value without a scheme stops the
server at startup. An empty field means the default, and the loopback rule above
still applies to whatever is entered. With an SSH forward, the text goes to the
machine at the other end of it (see [PRIVACY.md](mcpb/PRIVACY.md)).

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

### Usage 1 — running the agent itself on a local model

Everything above installs the MCP server, which is usage 2. Usage 1 needs no
install: it is oMLX's own command.

```bash
omlx launch claude --model <model-id>
```

If that gives you `401 Invalid bearer token` while the oMLX log shows no incoming
request, you are hitting [#2715](https://github.com/jundot/omlx/issues/2715). Until
it is fixed, use the wrapper in this repo, which works around it and
[#2716](https://github.com/jundot/omlx/issues/2716) without touching your config:

```bash
cp bin/claude-local ~/bin/ && chmod +x ~/bin/claude-local
claude-local --model <model-id>
```

The model must have a context window of **at least 48K** — Claude Code refuses
smaller ones outright, which rules out some otherwise capable models (`Qwen3-32B` is
40,960 and cannot be used). Run `local_models`, or check `max_context_window` at
`/v1/models/status`, before picking.

## Tools

| Tool | Purpose |
|---|---|
| `local_summarize` | Summarize, with a sentence budget and optional focus |
| `local_rewrite` | Rewrite per an instruction — ASR cleanup, tone, formatting |
| `local_classify` | Assign text to one of a set of categories |
| `local_complete` | Arbitrary prompt; the escape hatch |
| `local_translate` | Translate a text file, page by page, into an HTML file with both languages side by side |
| `local_models` | List available models, context windows, and what is loaded |

The first four take the text itself, or `input_path` and `output_path`: see
[What stays on your machine](#what-stays-on-your-machine). `local_translate` takes paths only.

### Translating a document

`local_translate` takes a UTF-8 text or Markdown file, a new `.html` file and a language. For a
PDF with a text layer, extract the text first; `pdftotext` (from Poppler) keeps the pages:

```bash
pdftotext paper.pdf paper.txt
```

Do not add `-layout` for a paper with two columns: it puts the two halves of a line next to
each other, and the model gets broken sentences. For one column with many tables it helps.

Then ask Claude to translate `paper.txt` into `paper.zh.html`, by path. The HTML file shows the
original on the left and the translation on the right, page by page. It marks pages that
failed, that were cut off, and numbers of the original that the translation does not have.
Nobody has checked the translation: that is why the original is next to it.

A long document takes long: 100 pages are about 20 minutes on a fast Mac. The tool reports its
progress, so Claude Code does not give up on it.

Claude gets the name of the task, the two paths, the size of the input, the numbers of pages and parts, which of them
failed, were cut off or have numbers to check, the model, the time, and a fixed note on what to do
with the file. It gets nothing of the text. An agent that goes looking can still learn a little from the lists, because it chooses
`language`: look at that word when you approve the call. The page asks browsers not to
translate it, because Chrome would send the text to Google.

It sends four pages at a time and allows each 10 minutes, or `OMLX_TIMEOUT` if that is
longer. The file is written at the end: when the call is cancelled, there is none. One call
takes at most 2,000 parts of up to 2,500 characters. Set `OMLX_MODEL`, or name a model:
without either, the first loaded model is used, and that can be one for OCR ([#50](https://github.com/PsychQuant/omlx-connector/issues/50)).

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

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `OMLX_BASE_URL` | `http://127.0.0.1:8000` | oMLX server; empty = default. Non-loopback refused unless `OMLX_ALLOW_REMOTE=1` |
| `OMLX_ALLOW_REMOTE` | unset | Set to `1` to permit a non-loopback host you own. Covers only the host in `OMLX_BASE_URL`: a redirect to any host other than that one or this machine is refused |
| `OMLX_TOKEN` | unset | API key of oMLX, if it requires one: see [oMLX with an API key](#omlx-with-an-api-key) |
| `OMLX_MODEL` | unset | Default model id. If unset, the first loaded model is used, else the first available |
| `OMLX_TIMEOUT` | `120` | Per-request timeout in seconds. Cold starts need headroom. `local_translate` waits at least 600 |
| `OMLX_CONNECTOR_NO_BANNER` | unset | Suppress the stderr startup line |

### oMLX with an API key

Once an API key is set in oMLX, it refuses requests without one, and every tool fails until
the MCP server has the key too. Put it in `OMLX_TOKEN`, in the environment that starts the
server:

- **Claude Code**: export the variable in the shell that you start `claude` from. Or put it
  under `env` in `~/.claude/settings.json`: that works however Claude Code is started, but the
  key is then in a plain text file, so do not do this if you share or publish that file.
- **Codex**: add `env = { OMLX_TOKEN = "..." }` to the server in `~/.codex/config.toml`. The
  same caution applies.
- **Claude Desktop**: the bundle has no field for the key yet
  ([#22](https://github.com/PsychQuant/omlx-connector/issues/22)). Use the setting below.

To keep the key out of files, store it in the macOS keychain once, and read it from there in
your shell profile. The first command asks for the key:

```bash
security add-generic-password -s omlx-api-key -a "$USER" -w
export OMLX_TOKEN="$(security find-generic-password -s omlx-api-key -a "$USER" -w)"
```

Everything that Claude Code starts from that shell can read the variable. `bin/claude-local`
reads it too and passes the key on the command line, where other programs can see it
([#8](https://github.com/PsychQuant/omlx-connector/issues/8)).

The key is sent only to the address in `OMLX_BASE_URL`, and requests to this machine do not use
a proxy. The server cannot tell whether the program at that address is oMLX. A redirect to another address does
not get it, and another machine gets it only over `https`. When oMLX refuses a request, the
error says whether the key is missing, wrong or was held back.

Without a key: oMLX can skip the check for programs on this machine. This is a setting in the
oMLX app (`auth.skip_api_key_verification` in its settings file). It has an effect only while
oMLX listens on this machine alone. Change it yourself and do not ask an agent to: the settings
file also holds the key.

`127.0.0.1` is the default rather than `localhost` because the latter can resolve to
`::1` first, which a server bound only to IPv4 will refuse.

## Signing & notarization

`make install` signs ad-hoc, which is fine on the machine that built it. For
distribution:

```bash
export DEVELOPER_ID="<Developer ID certificate SHA-1>"
export NOTARY_PROFILE="<notarytool keychain profile>"
make release-signed
```

## Related

`omlx launch claude` — running the agent itself on a local model — is a separate
concern handled upstream. Two issues found while setting that up are filed there:

- [jundot/omlx#2715](https://github.com/jundot/omlx/issues/2715) — `ANTHROPIC_BASE_URL`
  set by the launcher is silently overridden by a `~/.claude/settings.json` `env`
  block, producing a 401 whose request never reaches the server
- [jundot/omlx#2716](https://github.com/jundot/omlx/issues/2716) —
  `CLAUDE_CODE_MAX_CONTEXT_TOKENS` is ignored when the model ID carries a `[1m]`
  suffix, which happens on plans where Opus is auto-upgraded to 1M context

## License

MIT
