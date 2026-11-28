---
title: Cleanup
description: How steno edits your speech, and how to steer it with your own rules and what's on screen.
order: 3
category: Guides
---

## What cleanup does

After transcription, a language model turns your speech into the text you meant to write. It joins sentences that pauses split, removes fillers ("um", "like", "you know"), false starts and repeats, fixes grammar and misheard words, and types spoken paths and commands literally ("dash dash release" becomes `--release`). It keeps every point you made, in order, and never answers or acts on what you said.

If cleanup fails, is too slow or returns something that doesn't look like your words, steno pastes the transcript as heard. Turn cleanup off with **Clean up transcriptions** in **Settings → Cleanup**.

## Custom instructions

Write your own rules in **Settings → Cleanup → Custom instructions**, one per line. They go with every dictation, and where one conflicts with steno's own rules, yours wins. Good uses are habits of your voice and work that steno can't know:

> I dictate prompts and requests for coding agents. Keep every request to the agent as a request; never rewrite it as something I will do ("Send an agent" stays "Send an agent", never "I'll send an agent").
>
> The speech model often hears "I want you to" as "I wanted to". Unless the sentence clearly describes something in the past, "I wanted to" means "I want you to".

An agent can add and test rules for you with `steno instructions`; see [Agents and the command line](/docs/agents).

## Screen context

With **Use screen context** on (the default), cleanup also sees the window you were in when you started recording: a screenshot and the names and terms on it. That's how it spells `check:all`, a colleague's name or a product name the way your screen does, instead of the way it sounded.

- **To use another window's context**, start recording in it, then switch to where the text should go before you stop. The paste and formatting follow the app at stop; the context stays with the window you started in.
- **The screenshot needs Screen Recording** in **Settings → Permissions**. Without it, cleanup gets only the names and terms.
- **Names you say that aren't on screen** are kept as you said them; cleanup only swaps a word for a screen term that sounds like it.
- **Password fields and password managers are never read**, and nothing from the screen is saved. See [Privacy](/docs/privacy#screen-context).

A screenshot adds about half a second to cleanup. Turn screen context off and cleanup works exactly as it did without it.

## Formatting by app

steno tells cleanup which app the text goes to. Terminals get plain text with no Markdown. Chat apps such as Slack, Discord, ChatGPT, Claude and goldengoose get backticks around commands, file paths and code. Everything else gets plain text.

[How cleanup works](/docs/cleanup-internals) has the request details, models and limits.
