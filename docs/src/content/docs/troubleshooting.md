---
title: Troubleshooting
description: Check permissions, shortcut delivery, focus and provider delays.
order: 6
category: Operations
---

## Check the installed build

```sh
~/.local/bin/steno.app/Contents/MacOS/steno --check
```

The report includes signature type, Accessibility and Microphone status, fn system behavior, event-tap availability, login registration and whether each provider has a saved key. macOS can attribute a process launched from Terminal to its host. Use **Settings → Permissions** in the normally launched app to see steno's own grants.

**Permissions stopped working after switching from a development build.** macOS uses the app's signature to identify it. Open **Settings → Permissions** in the installed release, check Accessibility and Microphone, and relaunch if prompted.

## Shortcut issues

**fn opens emoji or changes input.** In System Settings → Keyboard, change **Press 🌐 key to** to **Do Nothing**. With fn bound, **Settings → Permissions** offers a Keyboard Settings shortcut when a system action is configured.

**A shortcut stops working in a password field.** Secure Keyboard Entry can hide ordinary key events, including Esc, from the event tap. Modifier-only shortcuts still receive flag changes. Use a right modifier or fn in General. On a keyboard that handles fn locally, choose a right modifier or a combination.

## Check a paste destination

```sh
~/.local/bin/steno.app/Contents/MacOS/steno --probe-focus --delay 3
```

Focus the destination during the three-second delay. The command prints accessibility facts and steno's verdict. An editable or unknown verdict allows a paste attempt. A non-editable verdict leaves the result on the clipboard. If an app misses the paste, press Command-V there or recover the text from Recent.

## Diagnose slow transcription

Run the installed app's bundled clip with time for the recording-start probe to answer.

```sh
~/.local/bin/steno.app/Contents/MacOS/steno --transcribe-file ~/.local/bin/steno.app/Contents/Resources/transcription-test.m4a --probe-lead 5
```

The command uses your configured providers and prints the probe outcome, any fallback start, the winning model and stage timings. Run it again without `--probe-lead 5` to compare against a cold request. Compare timings with the same clip and models, since network conditions and provider load can affect the result.

If neither model responds, check your network, model IDs and provider keys. For a failed dictation, choose **Retry Last Recording** before starting another recording.
