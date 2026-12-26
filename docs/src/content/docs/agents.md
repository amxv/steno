---
title: Agents and the command line
description: Let a coding agent find a wrong transcript, fix the dictionary or your cleanup rules, and check the fix.
order: 6
category: Guides
---

## The steno command

The installer adds a `steno` command to `~/.local/bin`. It runs without opening any window, so a coding agent can use it as well as you. Start with:

```sh
steno help           # every command, grouped by what it's for
steno help triage    # how to find and fix a wrong transcript, step by step
```

If your shell can't find `steno`, add `~/.local/bin` to your PATH, or run `~/Applications/steno.app/Contents/MacOS/steno --install-command` to add it to an existing install.

## Ask an agent to fix a transcript

When steno gets something wrong, tell your agent what you said and what you got, and ask it to use `steno help triage`. It works through the same loop every time:

1. **Find the dictation** with `steno captures list` and `steno captures show`. This needs developer capture on, which keeps the ten newest dictations, up to 12 hours old, on your Mac; the agent asks before turning it on.
2. **Find the stage that went wrong**: the speech model, the dictionary or cleanup.
3. **Fix it the smallest way**: a dictionary entry for a misheard name, or one of your cleanup rules for a habit of your own, which it tries with `steno cleanup` before saving it with `steno instructions append`.
4. **Check the fix** with `steno captures rerun`, which cleans the same dictation again.

Edits reach the running app before your next dictation. Nothing needs a restart.

## Common commands

```sh
steno captures list                                  # recent dictations
steno dictionary add "Quorvex" --sounds-like "core vex"
steno instructions                                   # your cleanup rules
steno instructions append "Write numbers as digits."
echo "some raw text" | steno cleanup --app Slack --style markdown
steno screen-context --app Dia --image /tmp/dia.jpg  # what cleanup sees in a window
```

## Let an agent record audio

An agent can record through the running app and get the file's path, for example to capture a short message, or what's playing when **Include system audio** is on:

```sh
steno record --seconds 30     # prints ~/Music/steno/steno-<time>.m4a
steno record start            # open-ended; then
steno record stop             # saves and prints the path
```

You see the recording indicator the whole time and can stop it with your audio shortcut or discard it with Esc. steno won't start an agent's recording while you're dictating.

Every command and option is in the [command line reference](/docs/command-line). Agents working on steno's own code should read `AGENTS.md` in the repository.
