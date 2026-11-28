# Changelog

## Unreleased

### Added

- Optionally show your remaining Claude Console API credits in the menu bar and the Usage pane, with each credit grant's balance and expiry, including subscription and promotional grants. Connect a platform.claude.com session in Settings → Usage, or with `steno credits connect`.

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
