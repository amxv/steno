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

The report includes signature type, Accessibility and Microphone status, fn system behavior, event-tap availability, login registration and whether each provider has a saved key. macOS can attribute a process launched from Terminal to its host. Use **Permissions…** in the normally launched app to see steno's own grants.

**Permissions stopped working after a rebuild.** Reinstall with the same local signing identity created during setup. A different certificate or ad-hoc signature changes how macOS identifies the app. Open Permissions, check Accessibility and Microphone, and relaunch if prompted.

## Shortcut issues

**fn opens emoji or changes input.** In System Settings → Keyboard, change **Press 🌐 key to** to **Do Nothing**. With fn bound, steno's Permissions window offers a Keyboard Settings shortcut when a system action is configured.

**A shortcut stops working in a password field.** Secure Keyboard Entry can hide ordinary key events, including Esc, from the event tap. Modifier-only shortcuts still receive flag changes. Use a right modifier or fn in General. On a keyboard that handles fn locally, choose a right modifier or a combination.

## Check a paste destination

```sh
~/.local/bin/steno.app/Contents/MacOS/steno --probe-focus --delay 3
```

Focus the destination during the three-second delay. The command prints accessibility facts and steno's verdict. An editable or unknown verdict allows a paste attempt. A non-editable verdict leaves the result on the clipboard. If an app misses the paste, press Command-V there or recover the text from Recent.

## Diagnose slow transcription

From the source checkout, run the bundled clip with time for the recording-start probe to answer.

```sh
~/.local/bin/steno.app/Contents/MacOS/steno --transcribe-file Resources/transcription-test.m4a --probe-lead 5
```

The command uses your configured providers and prints the probe outcome, any fallback start, the winning model and stage timings. Omit the probe-lead option for a cold comparison in a fresh process. A probe can shorten the upload wait or reveal a stalled primary, but network and model load vary. Four measurements per condition with Whisper produced median times of 1.34 seconds cold and 1.15 seconds after a five-second probe lead. During a Qwen stall, the pending probe triggered both uploads at stop and Whisper answered in 0.56 seconds.

If neither model responds, check your network, model IDs and provider keys. For a failed dictation, choose **Retry Last Recording** before starting another recording.
