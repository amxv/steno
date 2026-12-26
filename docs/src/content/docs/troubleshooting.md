---
title: Troubleshooting
description: Fix permissions, the shortcut, pasting, screen context and slow transcription.
order: 8
category: Operations
---

## Start with a check

```sh
steno --check
```

It reports the signature, Accessibility, Microphone and Screen Recording, the fn key setting, the shortcut and whether each provider has a key. Run from Terminal, permissions can show Terminal's grants rather than steno's; **Settings → Permissions** in the app shows steno's own. If `steno` isn't found, use `~/Applications/steno.app/Contents/MacOS/steno`.

## Install and permissions

**A message says steno isn't allowed to do something.** Click **Open Settings** on it, turn steno on in the list, and try again. steno explains a missing microphone or Accessibility permission once each time it runs, so you can leave one off on purpose. After that it only mentions it. Screen Recording and system audio work only after you reopen steno. A screen recording that couldn't be saved to Downloads is still in `~/Movies/steno`, and **Copy Last Video** in the menu copies it.

**A message says something else is at ~/Applications/steno.app.** That app or folder isn't steno, so steno left it alone. Move or rename it, then open steno or run the installer again.

**A message says an old copy can't be removed.** steno works from `~/Applications`. Delete the copy it names in Finder, with an administrator's password if macOS asks for one.

**An update fails with "Operation not permitted".** Allow your terminal in System Settings → Privacy & Security → App Management, reopen it and run the installer again.

**A message says steno's files were deleted while it was open.** macOS looks at an app's files before it gives it the microphone or the screen, and gives it silence when they are gone. Quit steno and open it again. If it is gone, run the installer.

**A message says steno was updated but could not restart.** It still works, in the version from before the update. Quit it and open it again.

**The shortcut or paste stopped working after an update or a development build.** macOS ties permissions to the app's signature. Open **Settings → Permissions**, click **Relaunch steno**, or remove steno from the Accessibility list and allow it again.

## The shortcut

**fn opens emoji or switches input.** In System Settings → Keyboard, set **Press 🌐 key to** to **Do Nothing**.

**The shortcut doesn't work in a password field.** Secure input hides most key events. Use fn or a right-hand modifier in **Settings → General**.

## Pasting

**System audio is missing.** Turn on **Include system audio** in Settings → General. In System Settings → Privacy & Security → Screen & System Audio Recording, allow system audio for steno and relaunch it. Test with a spoken clip playing over headphones.

**The text didn't appear.** Copy the text from **Recent**. You can also press Command-V directly. To see how steno judges a field, run this and click the field within three seconds:

```sh
steno --probe-focus --delay 3
```

## Screen context

**macOS asks whether steno may bypass the private window picker.** macOS asks this about once a month for any app that captures windows directly, sometimes mid-dictation. Click **Allow**, or turn off **Use screen context** in **Settings → Cleanup**.

**See what cleanup sees.** With the window open, run `steno screen-context --app "App Name" --image /tmp/screen.jpg`. It prints the names steno reads and saves the screenshot locally.

## Slow transcription

```sh
steno --transcribe-file ~/Applications/steno.app/Contents/Resources/transcription-test.m4a --probe-lead 5
```

This transcribes the bundled clip with your providers and prints which model answered and how long each stage took. Run it again without `--probe-lead 5` to compare a cold request. If neither model answers, check your network, model IDs and keys. After a failed dictation, choose **Retry Last Recording** before you record again.
