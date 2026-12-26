---
title: Privacy and storage
description: What leaves your Mac, when, and what steno keeps locally.
order: 7
category: Operations
---

## What leaves your Mac

| When | Sent to | What |
| --- | --- | --- |
| You start dictation | Your transcription provider, and your cleanup provider if it is another one | A short bundled speech clip to the first, and a free request to open the second's connection. Your speech stays on the Mac until you stop. |
| You finish dictation | Your transcription provider, and the fallback if it's on | The recording, with long pauses shortened. |
| You finish a screen recording | Your transcription provider, and the fallback if it's on | Your microphone, phrase by phrase, without the silence. The picture and system audio stay on the Mac. If cleanup is on, what you said then goes to your cleanup provider, as with a dictation. |
| Cleanup runs | Your cleanup provider | The transcript, the destination app's name, formatting rules, your dictionary terms, your custom instructions and, with screen context on, the screen context below. |
| Once a day | GitHub | A check for a newer release. |
| With the Claude balance connected | platform.claude.com only | Your Console session, to read the balance. |

Turning cleanup off skips the cleanup request entirely. What your providers keep depends on their own policies.

## System audio

**Settings → General → Include system audio** is off by default. When enabled, steno mixes the microphone with audio playing across apps, including calls and notifications. Both sources are in your saved recordings and in audio sent for dictation. Audio messages recorded with the audio shortcut stay local. System audio capture does not use the screen image.

## Screen context

With **Use screen context** on, steno reads the window you were focused on when you started recording, while you speak: the names and terms in it, through Accessibility, and a screenshot if you allowed Screen Recording. It sends them to your cleanup provider with that one dictation. Claude models get both; DeepInfra models get only the names and terms.

- It reads **only that one window**, not the rest of the screen or other displays.
- It reads **nothing** when a password field has focus, never reads a password field's contents, and never reads password managers (1Password, Bitwarden, LastPass, Passwords, Keychain Access) or System Settings.
- The screenshot and text stay **in memory for that dictation** and are never written to disk, history or logs.

Turn it off in **Settings → Cleanup**.

## What steno keeps

Everything stays in your user Library, in **Application Support → steno**:

- **Settings, dictionary and custom instructions.**
- **History**: your last 50 dictations, raw and final text. **Recent → Clear History** removes them.
- **Screen recordings**: the 20 newest in `~/Movies/steno`, with the names of what you clicked. The names come from macOS Accessibility. While you record, steno asks browsers and other apps built on Chromium to share the names on their pages, which they otherwise keep to themselves. It takes that back when the recording ends, and the app then decides when to stop. steno never notes your keystrokes, and names nothing you click in password managers.
- **Usage**: counts and costs per request for the Usage pane, with no text, for 60 days.

Provider keys and the Claude Console session are in your login Keychain, never in files or logs. Audio started with the audio shortcut stays on your Mac, in `~/Music/steno`, which keeps the ten newest recordings. A video you save to Downloads stays there until you delete it. A dictation you cancel with Esc is deleted from disk at once, and steno holds it in memory for 30 seconds so that you can recover it. A temporary dictation recording is deleted after delivery, or kept for **Retry** after a failure until your next recording. The [files reference](/docs/files) lists every file.
