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
- **Esc cancels**, during recording or while steno is still working. If that was a mistake, choose **Recover Cancelled Dictation** in the menu within 30 seconds. steno transcribes and cleans it up as usual, then copies the text instead of pasting it. A tap shorter than a third of a second is ignored.

You can also start and stop from the waveform menu.

## Record your mic and system audio

Turn on **Settings → General → Include system audio** to record sound from other apps along with your voice. Allow system audio recording when macOS asks. The indicator shows **Mic + System**. Playback stays audible, and steno adjusts the two levels independently as you speak. Headphones help keep the microphone from picking up the speakers a second time.

This applies to both shortcuts. **fn** sends the combined recording for transcription. **fn-Control** saves it locally. Turn the setting off to go back to microphone-only recording.

## Save an audio message

Press **fn** and **Control** together and let go to start a local recording, in either order. Nothing is transcribed. The indicator shows **Audio** and elapsed time. Tap **fn**, or press fn-Control again, to save an M4A in `~/Music/steno` and copy its full path. Paste the path with Command-V. Audio mode preserves pauses, needs no provider key and stops just before 20 minutes. Esc discards the recording for good. steno keeps the ten newest recordings in `~/Music/steno` and deletes older ones as it saves new ones, so move a file elsewhere to keep it.

If you started with **fn**, you can finish with the audio shortcut to save the recording instead of sending it for transcription. The usual ten-minute limit and pause shortening apply. Both actions are also available in the waveform menu.

## Show something to a coding agent

Press **fn** and **Shift** together and let go to record the display your pointer is on, with your microphone and system audio. Talk while you show what you mean, then tap **fn**, press fn-Shift again, or click the stop button on the indicator. A moment later steno pastes the clip's path into the focused text field, with what you said and clicked:

```text
Screen recording, 0:14
/Users/you/Movies/steno/2026-12-23-143900
Look closer with `steno clips show 2026-12-23-143900`, see `steno help clips`.

0:03  When I open this menu,
0:07  [clicked "Settings" button in goldengoose]
0:09  it flickers for a moment.
```

So click into your agent's chat before you stop. The text is on your clipboard too. The agent can then look at single moments with [`steno clips`](/docs/command-line#screen-recordings).

- **The recording follows you.** Move the pointer to another display, and the video goes on with that one.
- **The indicator shows the time**, with buttons for the microphone, to stop, to save to Downloads and to discard. It isn't in the video, and neither is the pointer. Clicking a button leaves the focus where it is.
- **Switch your microphone off and on** with the microphone on the indicator, as often as you like. It turns orange while it is off. What you say then is neither in the video nor in the text, and is never uploaded. The picture and system audio go on. Every recording starts with the microphone on.
- **To get just the video**, click the down arrow. steno stops, and saves the MP4 in your Downloads folder as `Screen recording 2026-12-23 at 14.39.00.mp4`. The text goes to your clipboard and isn't pasted. The first time, macOS may ask whether steno can use the Downloads folder.
- **You can't dictate meanwhile.** fn stops the recording, and the clip already has your words. Sound isn't muted, so you can hear the app you show. Headphones keep it out of your microphone.
- **Esc belongs to the app you show.** To throw a recording away, click ✕ on the indicator or choose **Discard Screen Recording** in the menu. Nothing is saved or copied.
- **Copy Last Video** in the menu copies the MP4 itself, for a chat with people.
- A recording stops after 20 minutes. steno keeps the 20 newest in `~/Movies/steno` and deletes older ones.

This needs **Screen Recording** in Settings → Permissions. The picture and system audio stay on your Mac. Your microphone goes to your transcription provider, as with a dictation. Your words are cleaned up like a dictation, if cleanup is on. steno waits up to five seconds for them. After that it pastes the clip without them, and puts the full text on your clipboard when they are there, unless you have copied something else. `steno clips text` prints them at any time.

Without microphone access steno still records the picture and system audio, but none of your words. It tells you as the recording starts, and the indicator shows a faint crossed-out microphone. Click it to open the right page of System Settings. Without Accessibility steno copies the clip instead of pasting it, and can't name what you clicked.

## Where the text goes

steno pastes into whatever text field is focused when the text is ready, so you can click into another field while you speak. Formatting follows the app that is in front when you stop: Markdown with backticks in chat apps such as Slack or goldengoose, plain text in terminals, plain text elsewhere.

By default the full text stays on your clipboard. If nothing editable is focused, steno shows **Copied to clipboard** and you can paste the text with Command-V. If steno can't paste because Accessibility is off, the message says so.
## Change the shortcut

In **Settings → General**, click **Record…** beside a shortcut and press the new shortcut: fn, fn with modifiers such as fn-Control, a right-hand modifier (Command, Option, Control or Shift), a key with modifiers, or F13 to F20. Some external keyboards handle fn themselves; a right-hand modifier works well there and also keeps working in password fields. **Launch at login** is in the same pane.

## Retry and recent text

If transcription fails, fix the connection or key and choose **Retry Last Recording** from the menu. If cleanup fails, steno pastes the uncleaned transcript and tells you.

**Recent** in the menu lists your last ten dictations; choose one to copy it. steno keeps 50 locally, and **Clear History** removes them.
