---
title: Using steno
description: Record, choose a paste destination, retry a recording and recover recent text.
order: 2
category: Guides
---

## Start, stop and cancel

Tap **fn** on its own to record. The tap completes on release, within one second. Using fn with another key leaves that shortcut available to the app you are using. A black pill shows a white waveform that moves with your voice. Tap again to finish. At ten minutes steno stops and processes the recording automatically.

While recording, steno mutes the current sound output if the device supports software mute or volume control. Music keeps playing silently. Sound returns as soon as you stop or cancel, even while transcription is still running. An output that was already muted stays muted.

You can stop to think mid-sentence. steno shortens any pause longer than one and a half seconds to that length before upload, so dead air costs no transcription time. Shorter pauses stay as recorded, and the timer still counts the full recording.

Press **Esc** during recording or processing to cancel. If you already stopped recording, an upload might already have reached the provider. An accidental tap producing less than 0.3 seconds of audio is discarded.

## Where the words go

You can move to another field while speaking. At stop, steno uses the frontmost app to choose a cleanup style. When the text is ready, it writes the clipboard and checks the field focused **at delivery**. A text input receives a simulated Command-V. If an app hides its editing state, steno attempts the paste there too. After a paste attempt, the pill normally disappears silently.

When the desktop or a non-text control has focus, or Accessibility is unavailable, a **Copied to clipboard** toast appears. If an app missed a paste, focus the intended field and press Command-V. The clipboard keeps the complete result until another copy replaces it.

## Change the shortcut

In **Settings → General**, click **Record…** and press the new shortcut. Choose fn, right Command, right Option, right Control, right Shift, a key with one or more standard modifiers, or F13 through F20 alone. Release the keys to save. Esc cancels capture. The new binding takes effect immediately.

Some external keyboards handle fn entirely in hardware. A right modifier is a good choice on those keyboards. Modifier taps also work under Secure Keyboard Entry, where combination shortcuts can stop reaching steno.

**Launch at login** is in the same pane. If macOS requires approval, open **Login Items** from General to allow steno. The toggle reflects the system registration.

## Retry and recent text

After a transcription error, fix the connection or provider key and choose **Retry Last Recording**. Starting another recording or quitting releases the retained audio. A cleanup error still delivers the dictionary-corrected text and shows a brief notice.

Open **Recent** for the ten latest delivered transcripts. Choose a timestamped preview to copy its full text. steno keeps up to 50 entries locally. **Clear History** at the bottom of Recent clears them all.
