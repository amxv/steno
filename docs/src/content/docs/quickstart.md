---
title: Quickstart
description: Install steno, grant access, add your keys and dictate your first sentence.
order: 1
category: Start
---

## Install

You need an Apple silicon Mac with macOS 26 or later and an administrator account. In Terminal, run:

```sh
curl -fsSL https://steno.ashray.xyz/install.sh | /bin/bash
```

steno appears as a waveform in the menu bar. It updates itself once a day. The installer also adds a `steno` command for the terminal; see [Agents and the command line](/docs/agents). While the repository is private, you need access to it and a signed-in GitHub CLI (`gh auth login`).

## Grant access

Choose **Settings…** from the waveform menu and open **Permissions**. steno opens it for you while something is missing. If you run into a missing permission later, the message has an **Open Settings** button that takes you to the right page of System Settings.

- **Microphone** to record.
- **Accessibility** for the shortcut and for pasting into the focused field. macOS 27 calls it **Device Control and Data Access**. If the shortcut still doesn't work after you grant it, click **Relaunch steno**.
- **Screen Recording** is optional. It lets cleanup see the window you dictate into, to spell names the way they appear there. macOS applies it after steno relaunches.

## Add your keys

1. **DeepInfra** transcribes your speech. Create a key at [DeepInfra](https://deepinfra.com/dash/keys), then in **Settings → Providers** click **Edit…** next to DeepInfra, paste it and click **Save**.
2. **Anthropic** runs cleanup on Claude. Create a key in the [Claude Console](https://platform.claude.com/settings/keys) and save it next to Anthropic the same way. Until you do, cleanup uses a DeepInfra model, so steno already works with one key.

Keys are stored in your login Keychain. To check them, click **Test** in **Settings → Transcription** and **Settings → Cleanup**.

## Dictate

Click into a text field. Tap and release **fn**, say "The meeting starts at nine tomorrow morning," then tap **fn** again. A colored indicator at the bottom of the screen follows your voice while you record. steno then shows transcription and cleanup, and the text is pasted into the field. By default it also stays on your clipboard.

Next: [Using steno](/docs/using-steno) covers shortcuts, cancelling and retrying; [Cleanup](/docs/cleanup) covers how your words are edited and how to adjust it.
