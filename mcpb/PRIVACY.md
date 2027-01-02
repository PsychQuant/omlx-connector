# Privacy

This server sends text to the oMLX server at the address you set, by default on your own
machine, and to nothing else (a redirect is described below). Whether the text has reached a
cloud model by another way depends on how you hand it over.

## Text in the conversation, and text in a file

The program that calls this server, such as Claude Desktop or Claude Code, runs on a cloud
model. Everything in the conversation has been sent to it, and so has the text that it passes
in a tool call and the text in the reply.

To keep a text from the cloud model, do not paste it. Name a file: the tools accept
`input_path` and `output_path`. This server then reads the file, sends the text to oMLX,
writes the result to the new file, and answers with the two paths, the size of the input,
the model, the time, whether the result was cut off, and for `local_classify` whether the
answer was one of the categories (not which). The reply and the error messages hold nothing
of the text. This protects the text as long as nothing else shows the two files to the cloud
model.

## Where your content goes

Text passed to any tool is sent over HTTP to an oMLX server, which by default is
`http://127.0.0.1:8000` — a loopback address on the same machine. This request never leaves
the host, unless something on the host forwards that port elsewhere (see below).

The server **refuses to start** if `OMLX_BASE_URL` names a non-loopback host, unless
`OMLX_ALLOW_REMOTE=1` is also set. That check is in the code, not in a configuration
file that could be edited by accident:

```
Refusing to send content to non-loopback host 'example.com'. This server exists so
that content stays on this machine. If 'example.com' is a machine you own, forward a
port of this machine to it over SSH and use that address: [...]
```

A host counts as this machine only in these spellings: `127.0.0.1` (or another 127.x.x.x
address written as four plain decimal numbers), `localhost`, or `[::1]`. Look-alike
names such as `127.example.com`, and spellings that different programs read as different
addresses (`0127.0.0.1`, `127.1`, `0x7f.0.0.1`), are refused. The same check applies to
redirects: if the server at the configured address answers with a redirect to a host the
check would refuse, the redirect is not followed and nothing is sent there.

**A loopback port can still lead elsewhere.** If the port you configure is an SSH forward,
or any other tunnel or proxy listening on this machine, the text goes on to the machine at
the other end of it. This server cannot see past the local port. Setting up such a forward
is the same decision as `OMLX_ALLOW_REMOTE=1`, made in your SSH configuration instead: use
it only to reach a machine you control. The README says how: [Using an oMLX on another Mac
you own](https://github.com/PsychQuant/omlx-connector#using-an-omlx-on-another-mac-you-own).

If you do set `OMLX_ALLOW_REMOTE=1`, content travels to whatever host you named, unencrypted
unless the address starts with `https://`. The guarantee then becomes whatever that host and
network provide. Only use it for a machine you control on a network you trust. The setting
covers that host only: if it answers with a redirect, the redirect is followed to the same
host, and refused to any other host. A redirect from `https` to `http` is refused as well.

**The API key.** The key is the one in `OMLX_TOKEN`. When that is not set, it is the one
in the settings file of oMLX on this machine. The server never changes that file, and it uses the
key only if the configured address is the one in it. The server cannot tell which program listens there: if
it is an SSH forward to another machine, that machine gets the key. Give a forward another port
than the one of the oMLX on this machine, or set `OMLX_TOKEN`. The key is sent with each
request to the configured address, and nowhere else: a redirect to another address does not
get it, and another machine gets it only over `https`, or through an SSH forward, which
encrypts it. With a key and an `http` address on another machine, the server sends nothing at
all. The key is not written to a file and does not appear in error messages.

## What is collected

Nothing. This server has no telemetry, no analytics, no crash reporting, and no
usage counters. It makes exactly two kinds of outbound request:

1. To the configured oMLX server, to list models and run completions.
2. Nothing else.

The plugin wrapper (`omlx-connector-wrapper.sh`, used only in the Claude Code plugin
distribution, not in this bundle) contacts `api.github.com` and
`objects.githubusercontent.com` to download the binary when it is missing or outdated.
That request carries no content — only the version being fetched. This MCPB bundle
ships the binary inside it and makes no such request.

## What is stored

This server holds no state between calls. It writes a file only when a call names an
`output_path`. That file holds the result, only your user account can read it, and an
existing file is never replaced. Two places are an exception: a disk without access rights,
such as exFAT or one that was mounted to ignore ownership, where others who use the disk can
read the file, and a shared cloud folder, which passes it on. The reply to such a call holds the
name of the task, the two paths, the size of the input, the model, the time, whether the result
was cut off or is one of your categories, and a fixed note.

An API key that you enter in the settings of the extension is stored by Claude Desktop as a
secret. This server only reads it when it starts.

The oMLX server it talks to may cache model state on disk (its KV cache), governed by
oMLX's own settings, not by this server. See
[oMLX](https://github.com/jundot/omlx) for how that cache works and where it lives.

## What is logged

A single startup line to stderr naming the version and configured base URL, which the
host application may capture in its logs. Suppress it with
`OMLX_CONNECTOR_NO_BANNER=1`.

Error messages may quote responses from the oMLX server. These are sanitized of
control characters before display, and bounded in length. Such a response can quote text that
was passed in the call. When the text came from a file, the response is not quoted at all.

## Third parties

None. Apple notarizes the released binary, which means Apple has seen the compiled
binary — not your data.
