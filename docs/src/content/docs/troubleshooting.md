---
title: Troubleshooting
description: Check permissions, shortcut delivery, focus and provider delays.
order: 6
category: Operations
---

## Check the installed build

```sh
/Applications/steno.app/Contents/MacOS/steno --check
```

The report includes signature type, Accessibility, Microphone and Screen Recording status, fn system behavior, event-tap availability, login registration and whether each provider has a saved key. macOS can attribute a process launched from Terminal to its host. Use **Settings → Permissions** in the normally launched app to see steno's own grants.

**The installer says it cannot write to /Applications.** steno installs to `/Applications`, which only administrator accounts can change without `sudo`. Run the installer from an administrator account.

**An update fails with "Operation not permitted".** macOS can require the **App Management** permission to replace apps in `/Applications`. Allow your terminal in System Settings → Privacy & Security → App Management, quit and reopen it, and run the installer again.

**Permissions stopped working after switching from a development build.** macOS uses the app's signature to identify it. Open **Settings → Permissions** in the installed release, check Accessibility and Microphone, and relaunch if prompted.

## Shortcut issues

**fn opens emoji or changes input.** In System Settings → Keyboard, change **Press 🌐 key to** to **Do Nothing**. With fn bound, **Settings → Permissions** offers a Keyboard Settings shortcut when a system action is configured.

**A shortcut stops working in a password field.** Secure Keyboard Entry can hide ordinary key events, including Esc, from the event tap. Modifier-only shortcuts still receive flag changes. Use a right modifier or fn in General. On a keyboard that handles fn locally, choose a right modifier or a combination.

## Screen context

**macOS asks whether steno may bypass the private window picker.** With Screen Recording allowed, macOS asks again about once a month whether an app that captures windows directly may keep doing so. The prompt can appear while you dictate. Click **Allow** to keep screenshots in screen context, or turn off **Use screen context** in **Settings → Cleanup**.

**Check what cleanup sees.** Run this with the window you dictate into open:

```sh
/Applications/steno.app/Contents/MacOS/steno screen-context --app "App Name" --image /tmp/steno-screen.jpg
```

It prints the names and terms steno reads from that app's focused window and writes the screenshot to the file. Nothing is uploaded. No screenshot means Screen Recording isn't granted to the process that ran the command; macOS can attribute a command run from Terminal to Terminal.

## Check a paste destination

```sh
/Applications/steno.app/Contents/MacOS/steno --probe-focus --delay 3
```

Focus the destination during the three-second delay. The command prints accessibility facts and steno's verdict. An editable or unknown verdict allows a paste attempt. A non-editable verdict leaves the result on the clipboard. If an app misses the paste, press Command-V there or recover the text from Recent.

## Diagnose slow transcription

Run the installed app's bundled clip with time for the recording-start probe to answer.

```sh
/Applications/steno.app/Contents/MacOS/steno --transcribe-file /Applications/steno.app/Contents/Resources/transcription-test.m4a --probe-lead 5
```

The command uses your configured providers and prints the probe outcome, any fallback start, the winning model and stage timings. Run it again without `--probe-lead 5` to compare against a cold request. Compare timings with the same clip and models, since network conditions and provider load can affect the result.

If neither model responds, check your network, model IDs and provider keys. For a failed dictation, choose **Retry Last Recording** before starting another recording.
