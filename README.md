# steno

steno is a native macOS menu bar app for dictation. Tap fn, speak, then tap again to paste the transcript into the focused field. The result stays on the clipboard.

## Install

On an Apple silicon Mac running macOS 26 or later, run:

```sh
curl -fsSL https://steno.ashray.xyz/install.sh | /bin/bash
```

The installer verifies the latest GitHub release, installs `~/.local/bin/steno.app` and opens it. A per-user LaunchAgent checks daily and installs newer releases. See the [installation and update guide](https://steno.ashray.xyz/docs/quickstart).

## First dictation

1. Open **Permissions…** from the menu bar and grant Microphone and Accessibility access.
2. Sign in to DeepInfra, create an API key and copy it when shown. [DeepInfra API keys](https://deepinfra.com/dash/keys)
3. Open **Settings → Providers**, click **Edit…** next to DeepInfra, paste the key and click **Save**. Click **Test** in **Settings → Transcription** to transcribe the bundled sample. steno stores the key in your login Keychain.
4. Focus a text field, tap and release **fn**, speak, then tap **fn** again. Your configured provider transcribes the recording.

## Development

Source builds require Xcode 26 with Swift 6.2 and `just` (available via `brew install just`). From a checkout, run `just setup-signing` to create a local identity in a dedicated keychain, then `just build` to produce the signed bundle at `.build/steno.app`. Run `swift test` for the unit suite. To install a development build locally, run `just install`.

To package a release on Apple silicon, use the same signing keychain as the preceding release and run `just release`. The ZIP and its SHA-256 checksum file are in `.build/release/`. Use the app's version prefixed with `v` as the GitHub release tag.

### Cleanup corpus

The live cleanup corpus in `Tests/StenoCoreTests` sends each sample to the cleanup model in your saved settings and checks the result. It is opt-in and billable:

```sh
STENO_LIVE_CLEANUP=1 STENO_LIVE_CLEANUP_KEY=<cleanup provider key> swift test --filter liveCleanupCorpus
```

Add `STENO_LIVE_CLEANUP_PRINT=1` to print every output. Keep real dictations out of the repository. To test them too, put them in a JSON array outside version control, such as `tmp/cleanup-cases.json`, and set `STENO_LIVE_CLEANUP_CASES` to its path. Each case needs `name` and `raw`. Optional fields are `style`, `vocabulary`, `contains`, `excludes`, `exactExcludes` (case-sensitive), `capitalized`, `question`, `minWords` and `maxWords`.

### Developer audio capture

For accuracy, cleanup and latency work, steno can keep every dictation's audio with a record of what each stage produced. This setting has no UI and is off by default. Turn it on for the installed app, then quit and reopen steno:

```sh
defaults write com.amxv.steno DeveloperSaveDictationAudio -bool true
```

Each dictation that transcribes successfully lands in `~/Library/Application Support/steno/developer-recordings/` under a `<date>-<time>-<id>` stem:

- `.m4a` is the upload the transcription model received, with long pauses shortened.
- `-original.m4a` is the untrimmed recording, written only while capture is on.
- `.json` records the app version, target app and formatting style, recording and trimmed seconds, upload size, configured and answering transcription models with any fallback reason, raw transcript, dictionary-corrected text, cleanup model and outcome, cleaned and delivered text, and the stage timings.

Nothing in this folder is uploaded. Turning capture off stops new files but keeps existing ones. To turn it off and clear the archive:

```sh
defaults delete com.amxv.steno DeveloperSaveDictationAudio
rm -rf ~/Library/Application\ Support/steno/developer-recordings
```

## License

steno is licensed under the [Apache License, Version 2.0](LICENSE).
