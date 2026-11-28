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
3. Open **Settings → Models → Providers**, click **Edit…** next to DeepInfra, paste the key and click **Save**. Click **Test** under **Transcription** to transcribe the bundled sample. steno stores the key in your login Keychain.
4. Focus a text field, tap and release **fn**, speak, then tap **fn** again. Your configured provider transcribes the recording.

## Development

Source builds require Xcode 26 with Swift 6.2 and `just` (available via `brew install just`). From a checkout, run `just setup-signing` to create a local identity in a dedicated keychain, then `just build` to produce the signed bundle at `.build/steno.app`. Run `swift test` for the unit suite. To install a development build locally, run `just install`.

To package a release on Apple silicon, use the same signing keychain as the preceding release and run `just release`. The ZIP and its SHA-256 checksum file are in `.build/release/`. Use the app's version prefixed with `v` as the GitHub release tag.

## License

steno is licensed under the [Apache License, Version 2.0](LICENSE).
