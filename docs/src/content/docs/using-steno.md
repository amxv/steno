---
title: Using steno
description: Record, cancel, change the shortcut, retry a recording and recover recent text.
order: 2
category: Guides
---

## Record

Tap **fn** on its own to start, speak, and tap it again to finish. Pressing fn together with another key leaves that shortcut to the app you're in. A recording stops by itself after ten minutes.

- **An indicator floats at the bottom of the screen** while you record: a circle in a new color each time, with a ring that rises with your voice and rests when you pause.
- **Pauses are fine.** Stop to think as long as you like; long silences are shortened before upload, so they cost nothing.
- **Sound is muted** during mic-only recordings and comes back the moment you stop.
- **Esc cancels**, during recording or while steno is still working. A tap shorter than a third of a second is ignored.

You can also start and stop from the waveform menu.

## Record your mic and system audio

Turn on **Settings → General → Include system audio** to record sound from other apps along with your voice. Allow system audio recording when macOS asks. The indicator shows **Mic + System**. Playback stays audible, and steno adjusts the two levels independently as you speak. Headphones help keep the microphone from picking up the speakers a second time.

This applies to both shortcuts. **fn** sends the combined recording for transcription. **Hyper-A** saves it locally. Turn the setting off to go back to microphone-only recording.

## Save an audio message

Press **Hyper-A** (Control-Option-Shift-Command-A) to start a local recording. The indicator shows **Audio** and elapsed time. Press the shortcut again to save an M4A in `~/Music/steno` and copy its full path. Paste the path with Command-V. Audio mode preserves pauses, needs no provider key and stops just before 20 minutes. Esc discards the recording.

If you started with **fn**, you can finish with the audio shortcut to save the recording instead of sending it for transcription. The usual ten-minute limit and pause shortening apply. Both actions are also available in the waveform menu.

## Where the text goes

steno pastes into whatever text field is focused when the text is ready, so you can click into another field while you speak. Formatting follows the app that is in front when you stop: Markdown with backticks in chat apps such as Slack or goldengoose, plain text in terminals, plain text elsewhere.

By default the full text stays on your clipboard. If nothing editable is focused, steno shows **Copied to clipboard** and you can paste the text with Command-V.

Turn on **Settings → General → Copy audio path after dictation** to save the M4A sent for transcription, with long pauses shortened. steno pastes the transcript as usual. When **Audio path copied** appears, Command-V pastes the full path to the file in `~/Music/steno`. With no editable field, you get the path and can copy the transcript from **Recent**. If you copy something else during the paste, steno keeps your newer copy.

## Change the shortcut

In **Settings → General**, click **Record…** beside either shortcut and press the new shortcut: fn, a right-hand modifier (Command, Option, Control or Shift), a key with modifiers, or F13 to F20. Some external keyboards handle fn themselves; a right-hand modifier works well there and also keeps working in password fields. **Launch at login** is in the same pane.

## Retry and recent text

If transcription fails, fix the connection or key and choose **Retry Last Recording** from the menu. If cleanup fails, steno pastes the uncleaned transcript and tells you.

**Recent** in the menu lists your last ten dictations; choose one to copy it. steno keeps 50 locally, and **Clear History** removes them.
