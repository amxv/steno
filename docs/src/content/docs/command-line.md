---
title: Command line
description: Every steno command and option, for agents and scripts.
order: 9
category: Reference
---

`steno help` prints the overview and `steno help <command>` the details of one command; `--help` after any command does the same. Add `--json` for machine-readable output where a command offers it. A usage error prints that command's help.

## The steno command

`steno` in `~/.local/bin` is a small script that runs `~/Applications/steno.app/Contents/MacOS/steno`. The installer and `just install` write it with `steno --install-command`, which never replaces a `steno` it didn't write and says so when `~/.local/bin` isn't on your PATH. Run without arguments, it prints the help instead of starting the app.

## Dictations

| Command | Does |
| --- | --- |
| `steno captures list [--limit <n>] [--json]` | Recent developer captures, newest first: id, time, app, length, outcomes and the start of the text. Default limit 20. |
| `steno captures show [latest\|<id>] [--json]` | Every stage of one capture, with models, timings, custom instructions, screen terms and audio paths. Takes an id, id prefix or file stem. |
| `steno captures rerun [latest\|<id>] [--model <id>] [--json]` | Cleans the capture's raw transcript again with today's dictionary, prompt, model and instructions, beside the stored result. Sends the stored screen terms, without a screenshot. Billable. |

Captures exist only while developer capture is on; see [Files, settings and captures](/docs/files#developer-captures).

## Cleanup

`steno cleanup [options] < transcript.txt` cleans text from stdin the way a dictation is cleaned now. Billable.

| Option | Effect |
| --- | --- |
| `--style plain\|terminal\|markdown` | Formatting for the destination. Default `plain`. |
| `--app <name>` | The destination app the model is told about. Default `Notes`. |
| `--model <id>` | Another cleanup model, by ID from `steno models`. |
| `--instructions <text>` | Custom instructions for this run in place of the saved ones. |
| `--screen-terms <list>` | Comma-separated names, sent as if read from the screen. Applies while screen context is on. |

`steno screen-context [--app <name>] [--image <path>] [--json]` prints what a dictation started in that app, or the frontmost one, would send as screen context, and saves the screenshot to `--image`. Nothing is uploaded. The screenshot needs Screen Recording for the process running the command.

`steno models [--json]` lists the transcription models and the cleanup model IDs `--model` accepts.

## Your rules and words

| Command | Does |
| --- | --- |
| `steno instructions [show] [--json]` | The saved custom instructions, one rule per line. |
| `steno instructions append [<rule>]` | Adds a rule on its own line, unless an identical one is saved. |
| `steno instructions remove [<rule>]` | Removes a whole rule, or a passage that appears exactly once. |
| `steno instructions set [<rules>]` | Replaces all rules. |
| `steno instructions clear` | Removes all rules. |
| `steno dictionary list [--json]` | Every term with its sound-alikes. |
| `steno dictionary add <term> [--sounds-like <phrase>]...` | Adds a term, or merges sound-alikes into the term spelled the same way. |
| `steno dictionary remove <term> [--sounds-like <phrase>]...` | Removes the given sound-alikes, or the whole term without any. |

`append`, `remove` and `set` read the text from stdin when it isn't an argument. Edits take a lock shared with the app, which uses them from the next dictation.

## Screen recordings

These read clips that the user recorded with the screen shortcut. `<clip>` is a name from the list or a path. Without it, commands use the latest clip.

| Command | Does |
| --- | --- |
| `steno clips list` | Clips with their length and folder, newest first. |
| `steno clips text [<clip>] [--json]` | What the user said, cleaned up, and what they clicked, with times: the text that steno copies. Waits up to a minute if it is still being transcribed. |
| `steno clips show [<clip>] [--json]` | What the user said and clicked, where and when the screen changed, what flickered, for how long the microphone was off, and the stills, on one timeline. `--json` prints the recorder's timeline alone. |
| `steno clips sheet [<clip>] <picture.png>` | Up to 20 stills on one picture, and their times. |
| `steno clips frame [<clip>] --at <seconds> <picture.png>` | One moment as a full-size picture. |
| `steno clips assert [<clip>] [--no-flicker] [--settles-within <seconds>]` | Exits 0 if true, 3 if false, and 4 if it can't tell. |

A command can't start a screen recording. Only the user can.

## Recording audio

`steno record` asks the running app to record and save an M4A in `~/Music/steno`, the same file the audio shortcut saves, and prints its path. steno must be open. The recording uses steno's microphone permission, shows the recording indicator and includes audio from other apps when **Include system audio** is on. Nothing is transcribed, and the clipboard is left alone. The folder keeps the ten newest recordings, so copy a file elsewhere to keep it longer.

| Command | Does |
| --- | --- |
| `steno record --seconds <n> [--json]` | Records for 1 to 1199 seconds, then prints the saved file's path. |
| `steno record start [--json]` | Starts an open-ended recording and prints its id. |
| `steno record status [<id>] [--json]` | Whether a recording is running and for how long. With an id, also the outcome of the last one. |
| `steno record stop [<id>] [--json]` | Stops, saves and prints the path. |
| `steno record cancel [<id>] [--json]` | Discards the recording. |

One recording runs at a time, up to 20 minutes. steno refuses to start while you are dictating or recording, or while a recording waits for Retry. If the command is interrupted the recording keeps going until `stop`, `cancel`, the audio shortcut or Esc ends it. The command exits 1 when the recording fails or you cancel it.

## Account and diagnostics

| Command | Does |
| --- | --- |
| `steno credits [--json]` | Claude API balance, grants and month-to-date spend for each organization. |
| `steno credits connect [--json] < session.txt` | Checks and saves a platform.claude.com `sessionKey` cookie, or a Cookie header with it. |
| `steno credits disconnect` | Removes the saved session. |
| `steno --check` | Signature, permissions, fn setting, shortcut, login item and saved keys. |
| `steno --probe-focus [--delay <seconds>]` | How steno judges the focused field for pasting. |
| `steno --transcribe-file <audio> [--style plain\|terminal\|markdown] [--probe-lead <seconds>]` | Transcribes and cleans a file with your providers, with stage timings. |
| `steno --version` | The installed version. |

## Environment

| Variable | Effect |
| --- | --- |
| `STENO_DATA_DIR` | Read and write another folder instead of `~/Library/Application Support/steno`. Use a temporary folder when testing commands. |
| `STENO_PROVIDER_KEY` | A provider key for `cleanup` and `captures rerun`, in place of the Keychain. |
| `STENO_CONSOLE_SESSION` | A Console session for `credits`, in place of the Keychain. |
| `STENO_COMMAND_DIR` | Where `--install-command` writes `steno`, in place of `~/.local/bin`. |
