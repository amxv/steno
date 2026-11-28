---
title: Quickstart
description: Build the menu bar app, grant access and dictate your first sentence.
order: 1
category: Start
---

## Install from source

Use an Apple silicon Mac running macOS 26 or later, Xcode 26 with the Swift 6.2 toolchain, and `just`. You need a checkout of the steno source and an API key for DeepInfra or another OpenAI-compatible provider.

Run these commands from the root of the checkout.

```sh
just setup-signing
just install
```

The first command creates a local signing identity in a dedicated keychain. Later runs reuse it. Keep that identity when upgrading so macOS can recognize subsequent builds. The second command builds, signs and installs `~/.local/bin/steno.app`, then starts it. Look for the waveform in the menu bar. To install without opening the app, use `just install-no-launch`.

## Grant access and add a key

1. Choose **Permissions…** from the waveform menu. Grant **Microphone** access for recording and **Accessibility** for the hotkey and automatic paste. If the hotkey remains unavailable after granting access, use **Relaunch steno** in Permissions.
2. Open **Settings… → Models**. Find **DeepInfra** under **Providers**, click **Edit…**, paste your API key, and click **Save**. See [Models and providers](/docs/models) to use your own endpoint.
3. Click **Test** under **Transcription**. You should see a sentence from the bundled recording and the elapsed time. The **Cleanup** test sends a separate sample sentence.

## Dictate a sentence

Click into a text field. Tap and release **fn**, say “The meeting starts at nine tomorrow morning,” then tap and release **fn** again. The pill shows recording time, then transcription and cleanup. Keep the destination field focused while processing finishes. The result stays on your clipboard after paste.

You can also start and stop from the waveform menu. For other shortcuts or a keyboard without a globe key, see [Using steno](/docs/using-steno).
