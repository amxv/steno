# Changelog

## [0.6.3](https://github.com/amxv/steno/releases/tag/v0.6.3) - 2026-12-26

### Changed

- steno is now built with a newer compiler (Swift 6.4.4). Nothing looks or works differently.

### Fixed

- A rare crash that was possible while macOS drew the stop button of a screen recording.

## [0.6.2](https://github.com/amxv/steno/releases/tag/v0.6.2) - 2026-12-26

### Fixed

- **Dictation no longer goes silent when steno updates while it is open.** macOS stopped giving the open steno any sound until you reopened it.

### Changed

- From this version on, steno restarts into an update by itself once you're not using it. It never interrupts a dictation or a recording.
- If steno is open while it updates from 0.6.1 or earlier, reopen it once to start using the new version.

## [0.6.1](https://github.com/amxv/steno/releases/tag/v0.6.1) - 2026-12-26

### Changed

- **steno now installs to the Applications folder in your home folder**, so it no longer needs an administrator account.
- Existing installs move there by themselves after this update, with your settings, keys, dictionary, history and permissions. If macOS does ask for a permission again, allow it once more.

## [0.6.0](https://github.com/amxv/steno/releases/tag/v0.6.0) - 2026-12-26

### Added

- **Buttons on the screen recording indicator**, next to the time: stop, save to Downloads and discard. The down arrow stops and saves the video as an MP4 in your Downloads folder. The text goes to your clipboard and isn't pasted.
- **Switch your microphone off and on during a screen recording** with the microphone button on the indicator. While it is off, your voice is in neither the video nor the text. System audio and the picture go on.
- **Recover a dictation you cancelled by mistake.** For 30 seconds after you press Esc, the menu shows **Recover Cancelled Dictation**. steno transcribes and cleans it up as usual, copies the text and adds it to Recent. Until then the recording is held in memory only.
- Messages about a missing permission have an **Open Settings** button that opens the right page of System Settings.

### Changed

- steno now says so when a screen recording has no microphone access, and when it can't paste because Accessibility is off. Your recording and text are kept as before.
- The timeline of a screen recording has fewer false flickers. Pressed buttons and rows that light up under the pointer are listed on their own, and fast scrolling and typing are no longer reported as flickers.
- A timeline now says where so much of the screen moved that a flicker could have gone unseen.

### Fixed

- Starting a second copy of steno, such as a build from source, no longer deletes a dictation in progress in the first.
- A click in a screen recording is kept when its app is too busy to name it.
- Your voice in a screen recording stays in sync when a busy Mac loses a moment of microphone sound.

## [0.5.1](https://github.com/amxv/steno/releases/tag/v0.5.1) - 2026-12-23

### Fixed

- A screen recording now lists a flash although something small, such as a spinner, moves elsewhere on the screen. Before, a strong spinner could hide it.
- A spinner that starts or stops is no longer listed as a flicker.

## [0.5.0](https://github.com/amxv/steno/releases/tag/v0.5.0) - 2026-12-23

### Added

- **Screen recordings follow you** from one display to another. Move the pointer over, and the video goes on with that display.
- `steno clips text` prints what you said and clicked in a recording, and waits if it is still being transcribed. `--json` gives the same to scripts.

### Changed

- A screen recording is now pasted into the focused text field when you stop, like a dictation, and stays on the clipboard.
- What you say in a recording is cleaned up like a dictation, if cleanup is on. steno waits up to five seconds for your words, so the pasted text is usually complete.
- Screen recordings start in about half the time.
- **Clicks on web pages have their real names.** While you record, steno asks browsers and Electron apps for the names of buttons and links, instead of reading the text beside a click from the picture. Apps that share no names, such as Spotify, are listed by window.

## [0.4.4](https://github.com/amxv/steno/releases/tag/v0.4.4) - 2026-12-23

### Added

- **Screen recordings for coding agents.** Press fn and Shift together to record the display your pointer is on, with your microphone and system audio. Tap fn to stop. steno copies the clip's path, what you said and what you clicked, with times, ready to paste into an agent's chat. It needs Screen Recording in Settings → Permissions.
- `steno clips` lets an agent look closer: a timeline of what changed and flickered, single moments as pictures, and all stills on one picture. The skill in `skills/steno-clips` teaches agents to use it.
- The menu can discard a screen recording, and copy the last video itself.

The picture and system audio stay on your Mac. Your microphone goes to your transcription provider, as with a dictation. steno keeps the 20 newest clips in `~/Movies/steno`. The recorder is [kine](https://github.com/amxv/kinescope), a separate program inside steno that runs only while you record.

## [0.4.3](https://github.com/amxv/steno/releases/tag/v0.4.3) - 2026-12-22

### Added

- **Claude Opus 5.6** for cleanup, in Settings → Cleanup. It costs the same as Claude Opus 5.5 did. Claude Opus 5.5 Fast is still available, because Anthropic doesn't offer fast mode for Opus 5.6.

### Changed

- **Claude Sonnet 5.6** replaces Claude Sonnet 5.5 as the default cleanup model, at the same price. If you were using Claude Opus 5.5 or Sonnet 5.5 with steno's settings, steno moves you to the 5.6 version. Custom model setups stay as they are.

### Removed

- Claude Opus 5.5 at standard speed and Claude Sonnet 5.5 are no longer in the cleanup model list. You can still use either one through **Custom…**.

## [0.4.2](https://github.com/amxv/steno/releases/tag/v0.4.2) - 2026-12-20

### Changed

- The audio shortcut is now **fn-Control**: press fn and Control together, in either order, to record a local audio message without transcribing it. Tap fn, or press fn-Control again, to save the M4A in `~/Music/steno` and copy its path. Settings → General still lets you choose another shortcut, including fn with other modifiers.
- `~/Music/steno` keeps only the ten newest recordings, from the audio shortcut and `steno record`. Saving a new one deletes older ones.
- Developer captures keep only the ten newest dictations, each for at most 12 hours.

### Removed

- **Copy audio path after dictation**. Dictation with fn pastes the transcript and leaves it on the clipboard without saving the audio. Use the audio shortcut to save a recording and copy its path.

## [0.4.1](https://github.com/amxv/steno/releases/tag/v0.4.1) - 2026-12-13

### Added

- Turn on **Include system audio** in Settings → General to mix audio from other apps with your microphone. steno balances the two as volumes change and keeps overlaps from clipping. Dictation transcribes the mix; Hyper-A saves it locally. It is off by default, and macOS asks for permission the first time.
- `steno record` lets agents and scripts record through the running app and get the saved M4A's path: `steno record --seconds 30`, or `record start`, `status`, `stop` and `cancel`. The recording indicator shows the whole time, and your audio shortcut or Esc stops it. It never interrupts your own dictation and leaves the clipboard alone.

## [0.4.0](https://github.com/amxv/steno/releases/tag/v0.4.0) - 2026-12-13

### Added

- Press **Hyper-A** (Control-Option-Shift-Command-A) to record a local audio message. Press it again to save an M4A in `~/Music/steno` and copy its path. Audio messages preserve pauses, need no provider key and can run for just under 20 minutes. Change the shortcut in Settings → General.
- Finish a regular dictation with the audio shortcut to save the recording without sending it for transcription.
- Turn on **Copy audio path after dictation** in Settings → General to paste the transcript as usual and leave the path to the saved recording on the clipboard. This option is off by default. Saved recordings stay on your Mac until you delete them.

## [0.3.0](https://github.com/amxv/steno/releases/tag/v0.3.0) - 2026-11-28

### Added

- Screen context for cleanup: while you speak, steno reads names and terms from the window where you started recording and, with Screen Recording allowed, sends a small screenshot of it, so on-screen names come out spelled correctly. Secure fields and password managers are skipped, and the screenshot is never saved. Turn it off in Settings → Cleanup.
- Custom cleanup instructions in Settings → Cleanup, sent with every cleanup request.
- Your remaining Claude API balance appears in the menu and refreshes each time you open it. Settings → Usage shows the balance per organization, monthly spend and each credit grant with its expiry.
- A global `steno` command for agents and scripts, with `steno help`, commands to read and edit custom instructions, and a step-by-step guide to fixing a wrong transcript.
- Add Word opens in its own small window.

### Changed

- A new recording indicator: a gradient circle in a different color for each recording, ringed by a waveform that follows your voice and settles when you stop speaking.
- steno now installs to /Applications. Existing installs in ~/.local/bin move there automatically on the next update, keeping settings, keys, dictionary and permissions.
- Permissions moved into a Settings pane.
- A redesigned website and rewritten documentation, with a new reference section.

## [0.2.0](https://github.com/amxv/steno/releases/tag/v0.2.0) - 2026-11-28

### Added

- Choose from six speech-to-text models and sixteen cleanup models in Settings. Cleanup now supports Anthropic's Claude models with prompt caching.
- The Usage pane estimates monthly cost by provider and shows what each available model would cost for your recent audio minutes or cleanup tokens.
- Command-line tools let you inspect captures, rerun cleanup with another model, list models and edit the dictionary. Dictionary edits take effect in the running app.
- An optional developer setting saves the original and uploaded audio alongside each transcript stage and any errors. Captures stay on your Mac and expire after 12 hours.
- Copy the install command directly from the website's home page.

### Changed

- Nemotron 3.5 Transcribe is the new default for speech. Cleanup defaults to Claude Sonnet 5.5 with an Anthropic key or GLM 5.3 Flash with a DeepInfra key. Existing custom model choices are preserved.
- Cleanup joins broken sentences, corrects grammar and misspoken words, and removes fillers and false starts. It processes sections of long dictations in parallel, so one rejected section can fall back to its transcript while the rest stay cleaned.
- Pauses longer than 1.5 seconds are shortened during recording, reducing the amount of audio uploaded.
- Settings now uses a sidebar with separate panes for transcription, cleanup, providers and the dictionary.

### Fixed

- The dictionary now recognizes single-word terms of six or more letters or digits even when transcription splits them into words, such as “paper trail” for “Papertrail.”

## [0.1.1](https://github.com/amxv/steno/releases/tag/v0.1.1) - 2026-11-28

### Added

- A one-line installer for Apple silicon downloads the signed app and verifies its SHA-256 checksum, signature and version before installing it for your macOS account.
- Automatic updates check daily and take effect at the next launch. You can also check manually, change the interval or turn updates off.
- steno is now available under the Apache 2.0 license.

## [0.1.0](https://github.com/amxv/steno/releases/tag/v0.1.0) - 2026-11-28

### Added

- First release for Apple silicon Macs running macOS 26 or later, with a guide to building, signing and installing from source.
- Tap **fn** or use the menu bar to start and stop dictation. You can change the shortcut, cancel with **Esc**, manage permissions and enable launch at login.
- A live waveform responds to your voice. steno prepares the microphone and provider key ahead of the first recording and mutes supported audio outputs while you speak.
- Transcribe with Qwen3 ASR on DeepInfra or configure an OpenAI-compatible provider. Settings stores keys in the login Keychain and lets you test each model. steno checks availability, can use a fallback model if the primary stalls and lets you retry a failed recording.
- A personal dictionary corrects names and sound-alikes. Optional cleanup formats the text for the destination app and falls back to the dictionary-corrected transcript if cleanup fails.
- Finished text is pasted into the focused field and stays on the clipboard. The Recent menu lets you copy earlier dictations or clear local history.
