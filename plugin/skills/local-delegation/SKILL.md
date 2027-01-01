---
name: local-delegation
description: Use when about to process content that may not be safe to send to a cloud API — recordings or transcripts of other people, unpublished research, student or client records, anything under NDA or IRB — to decide whether to delegate the work to a local model on oMLX instead, and how to do it well.
---

# Delegating work to a local model

You have `local_summarize`, `local_rewrite`, `local_classify`, `local_complete`,
`local_translate` and `local_models` available. They run on a local model via oMLX: on this machine, or on another
Mac of the user's if they set that up. You cannot tell which, so do not promise that a text stays
on this machine.

**You are a cloud model. Text that you have read has already left this machine.** So has
text that you write into a tool call, and text in a reply. The tools take their input in
two ways, and only one of them keeps the content from you:

| | What you pass | Who sees the content |
|---|---|---|
| **By path** | `input_path` and `output_path` | the local model only, as long as nothing else reads the files |
| **As text** | `text`, or `prompt` | you, then the local model |

## Confidential files: pass the path, and do not look

When the content must not reach a cloud model:

1. Do not open the file. No `Read`, no `cat`, `head` or `grep`, no conversion that prints
   the text. If you need to know something about it, ask the user.
2. Call the tool with `input_path` and a new `output_path` next to it. The file has to be
   plain UTF-8 text. For a PDF or a Word file, use a tool that writes the text to a file and
   does not show it to you.
3. Do not open the output either, and not the log of oMLX, which can quote the text. The
   reply says whether the result was cut off, and nothing about the content.
4. Tell the user where the result is, and let them read it and judge it. When the reply says
   `cut_off`, tell them that the end is missing: the file does not show it.

If the tools do not list `input_path`, the installed version is too old. Stop and say so. Do
not pass the text instead.

If the user pasted the text into the conversation, or you have read the file already, this
does not undo it. Say so plainly, and do not suggest that the local tools keep it private.

A file call can read any file that the user can read, also one that Claude Code is set to
refuse you. Do not use it to get at such a file.

## When to delegate

The local models are slower than answering directly and usually weaker. So the
question is not "can I use these" but "must I".

## The test: whose words are these?

Ask who authored the text in front of you.

**Someone else's own words → delegate locally.** A recording or transcript of another
person, a message they wrote, an interview, a student's submission, a client's file, a
colleague's unpublished draft. You are holding it because they gave it to you for a
purpose; sending it to a third-party service is a decision that was never yours to
make on their behalf.

**Your own words → no constraint.** Your notes, your code, your drafts, your published
work. Handle them however is fastest.

**The user's own summary of someone else's words → normally no constraint.** Once the
user has read a transcript and written a summary in their own words, that summary is
theirs. This is about the user. When you read the transcript, it has already left this
machine.

This test extends to cases no list would have covered, which is why it is a better
tool than a list of categories. When it genuinely does not resolve — jointly authored
material, an ambiguous consent scope — treat that ambiguity itself as the answer and
keep it local.

## Three cases the test does not cover

Beyond authorship, delegate locally when:

- **A rule says so.** NDA, IRB protocol, data-processing agreement, employer policy.
  The rule outranks your judgement about whether the content "seems sensitive".
- **The content identifies a living person who is not the user.** Names with medical,
  financial, legal, or disciplinary context. Even your own notes about a third party
  fall here.
- **You are offline or want to stay that way.** A local model works with no network, when
  oMLX runs on this machine.

## What this costs

Delegation is not free, and pretending otherwise leads to using it for everything and
then abandoning it.

**Cold start.** If the model is not already in memory, the first call loads it —
roughly 17 seconds for a 15 GB 4-bit model, longer for bigger ones. Call
`local_models` first: it reports which models are `loaded`. An already-loaded model
answers in about a second for short work.

**Memory.** A loaded model holds its full weights in unified memory and competes with
everything else running. Loading a 15 GB model on a machine already running a heavy
job can leave the system with almost nothing free. Before delegating a large batch,
consider whether something memory-hungry is running.

**Quality.** Local models are smaller. Two failure modes to watch for, both observed
on a 0.6B model:

- Asked for Traditional Chinese, it mixed Traditional and Simplified within one
  sentence. Asked for a Chinese summary, it answered in English.
- It classified "the effect size was too small and it disappeared after two weeks" as
  *positive*.

Neither happened on a 27B model. **Somebody has to read what comes back**: you, when the
text is not confidential, and the user, when it went by path. If the work matters and the
only available model is small, say so before you start.

## Using them well

**Reasoning is off by default** in the task-specific tools, because it costs roughly
3.5x the latency for work that rarely needs it. `local_complete` accepts
`thinking: true` for problems that genuinely require working-out. When reasoning is
on, allow generous `max_tokens` — the budget is spent on thinking first, and a tight
cap truncates the answer before it starts.

**Prefer the specific tool over `local_complete`.** `local_summarize`,
`local_rewrite`, and `local_classify` carry defaults tuned for their task, including
instructions that stop the model from prefacing its answer with commentary.

**`local_translate` is for documents.** It takes a text file and writes an HTML file with
both languages side by side. It takes minutes for a long one. The reply lists the pages or
parts that failed (`failed`), whose end is missing (`cut_off`) and whose numbers have to be compared
(`check_numbers`): pass these on to the user. Check with `local_models` that the model is a
general one, not one for OCR or speech, and name it.

**`local_classify` returns your own category strings.** It matches the model's reply
back onto the list you supplied: an exact match (after trimming surrounding punctuation,
quotes and brackets) wins; otherwise the **one** category the reply contains — which is
how a decorated reply such as "Category: bug." resolves; otherwise
`matched: false`. A reply that names two of your categories — "not a bug, a feature
request" — is `matched: false` too: the model has not chosen, and guessing the first
one mentioned scored wrong answers as right. It never invents a category. In a
call by path you only get `matched`; the category is in the output file, for the user.

**Batch work benefits most.** One summary is barely worth the cold start; forty
transcript segments are exactly what this is for, since the model stays loaded across
the run.

## When the server is not running

Every tool fails with a message naming the fix: start oMLX with `open -a oMLX` (or
`omlx start`). If the user's oMLX is on another Mac, the SSH forward to it
may be down instead. Ask before you start an oMLX here: it could take the port of the forward.
If oMLX is not installed at all, say so plainly rather than silently
falling back to processing the content in the cloud — that fallback is precisely the
outcome the user was trying to avoid.

## When these tools are the wrong shape for the job

These tools delegate one piece of work at a time, and you remain the agent — which
means the material passes through your context on the way in and out. That is fine
for a transcript to summarize, and wrong for a whole session's work on material that
must not reach a cloud model at all.

For that, the same module ships the other arrangement: **`omlx-claude`** runs Claude
Code itself on the local model, so nothing reaches a cloud API for the whole session.
Suggest it when the user is about to hand over a body of sensitive material large
enough that delegating piece by piece is the wrong unit — an entire corpus to work
through, a long session under NDA, work that has to continue offline (when oMLX runs on this machine).

Name the trade honestly when you do: every part of that session runs at the local
model's ability, including the planning, and the two failure modes above (fluent
wrong output, mixed scripts) then apply to the whole conversation rather than to one
delegated answer. It is not strictly better — it is a different bargain.
