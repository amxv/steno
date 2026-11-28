---
title: Quickstart
description: Install the menu bar app, grant access and dictate your first sentence.
order: 1
category: Start
---

## Install the app

On an Apple silicon Mac running macOS 26 or later, open Terminal and run the installer.

```sh
curl -fsSL https://steno.ashray.xyz/install.sh | /bin/bash
```

The installer downloads the latest stable release from GitHub, checks its SHA-256 digest and code signature, installs `/Applications/steno.app`, and opens it. Your account needs write access to `/Applications`, which administrator accounts have without `sudo`; on a standard account the installer stops and says so. Look for the waveform in the menu bar. While the repository is private, you need access and a signed-in GitHub CLI (`gh auth login`).

## Automatic updates

The installer registers a LaunchAgent for your macOS account. At noon local time each day it checks GitHub and installs a newer signed release. If your Mac is asleep at noon, the check runs when it wakes. An update takes effect the next time you open steno, so an active recording can finish.

To check for an update in Terminal, run:

```sh
/bin/bash /Applications/steno.app/Contents/Resources/install.sh --check
```

Use `--update` in place of `--check` to install an update immediately. Use `--disable-updates` to remove the daily job. Running the website installer again enables it.

### Moving from ~/.local/bin

Earlier releases installed `~/.local/bin/steno.app`. The next daily update, or running the website installer again, copies that install to `/Applications`, points the daily job there and removes the old bundle. If steno is open from the old location, or the daily job was loaded from it, a link to `/Applications/steno.app` stands in until a later update after you next log in, so nothing stops working. Settings, provider keys, the dictionary and history stay where they are. macOS keys Microphone, Accessibility and Screen Recording to steno's identity and signature rather than its folder, so the grants carry over. If the hotkey or paste stops working after the move, open **Settings → Permissions** and use **Relaunch steno**, or remove steno from the Accessibility list in System Settings and allow it again. If launch at login was on, steno registers itself again at its next launch from `/Applications`.

To choose a different interval, pass it in seconds to the installer. For example, `curl -fsSL https://steno.ashray.xyz/install.sh | STENO_UPDATE_INTERVAL=43200 /bin/bash` checks every 12 hours while logged in.

## Grant access and add a key

1. Choose **Settings…** from the waveform menu and open **Permissions** in the sidebar. steno opens it at launch while access is missing. Grant **Microphone** access for recording and **Accessibility** for the hotkey and automatic paste. If the hotkey remains unavailable after granting access, use **Relaunch steno** there. **Screen Recording** is optional: it lets cleanup see a screenshot of the window you dictate into, to spell names the way they appear on screen. macOS applies it after steno relaunches.
2. Sign in to DeepInfra, create an API key and copy it when shown. [DeepInfra API keys](https://deepinfra.com/dash/keys)
3. Open **Settings…** and choose **Providers** in the sidebar. Click **Edit…** next to **DeepInfra**, paste the key and click **Save**. steno stores the key in your login Keychain. To use a different endpoint, follow [Models and providers](/docs/models).
4. Cleanup runs on Claude by default. Create an API key in the [Claude Console](https://platform.claude.com/settings/keys), click **Edit…** next to **Anthropic** in **Providers**, paste it and click **Save**. Until you add it, cleanup uses GLM 5.3 Flash on DeepInfra, so dictation works with only the DeepInfra key.
5. Choose **Transcription** in the sidebar and click **Test** next to the primary model. You should see a sentence from the bundled recording and the elapsed time. The **Test** button in **Cleanup** sends a separate sample sentence.

## Dictate a sentence

Click into a text field. Tap and release **fn**, say “The meeting starts at nine tomorrow morning,” then tap and release **fn** again. The pill shows recording time, then transcription and cleanup. Keep the destination field focused while processing finishes. The result stays on your clipboard after paste.

You can also start and stop from the waveform menu. For other shortcuts or a keyboard without a globe key, see [Using steno](/docs/using-steno).
