# steno

steno is a native macOS menu bar app for dictation. Tap fn, speak, then tap again to paste the transcript into the focused field. The result stays on the clipboard.

## Install

On an Apple silicon Mac running macOS 26 or later, run:

```sh
curl -fsSL https://steno.ashray.xyz/install.sh | /bin/bash
```

The installer verifies the latest GitHub release, installs `/Applications/steno.app` and opens it. Your account must be able to write to `/Applications`, which administrator accounts can without `sudo`. A per-user LaunchAgent checks daily and installs newer releases. Installs from before steno moved to `/Applications` move there on their next update, keeping settings, keys and permissions. See the [installation and update guide](https://steno.ashray.xyz/docs/quickstart).

See the [changelog](https://steno.ashray.xyz/changelog) for what's new in each release.

## First dictation

1. Open **Settings → Permissions** from the menu bar and grant Microphone and Accessibility access. Screen Recording is optional: it lets cleanup see a screenshot of the window you dictate into, to spell names the way they appear on screen.
2. Sign in to DeepInfra, create an API key and copy it when shown. [DeepInfra API keys](https://deepinfra.com/dash/keys)
3. Open **Settings → Providers**, click **Edit…** next to DeepInfra, paste the key and click **Save**. Click **Test** in **Settings → Transcription** to transcribe the bundled sample. steno stores the key in your login Keychain.
4. Cleanup runs on Claude by default. Create an API key in the [Claude Console](https://platform.claude.com/settings/keys), then in **Settings → Providers** click **Edit…** next to Anthropic, paste it and click **Save**. Until you do, cleanup uses GLM 5.3 Flash on DeepInfra with your DeepInfra key.
5. Focus a text field, tap and release **fn**, speak, then tap **fn** again. Your configured provider transcribes the recording.

**Settings → Usage** estimates your monthly cost. It can also show your Claude API balance there and in the steno menu once you connect a platform.claude.com session. See [Claude API balance](https://steno.ashray.xyz/docs/models#claude-api-balance).

## Development

Source builds require Xcode 26 with Swift 6.2 and `just` (available via `brew install just`). From a checkout, run `just setup-signing` to create a local identity in a dedicated keychain, then `just build` to produce the signed bundle at `.build/steno.app`. Run `swift test` for the unit suite. To install a development build locally, run `just install`. It builds the current checkout, replaces `/Applications/steno.app`, quits the running steno, waits for it to exit and opens the new build. Run it again after each change you want to try in the app. `just install-no-launch` installs without opening steno. An earlier install in `~/.local/bin` is removed and its update job pointed at `/Applications`.

To package a release on Apple silicon, use the same signing keychain as the preceding release and run `just release`. The ZIP and its SHA-256 checksum file are in `.build/release/`. Use the app's version prefixed with `v` as the GitHub release tag.

### Cleanup corpus

The live cleanup corpus in `Tests/StenoCoreTests` sends each sample to the cleanup model in your saved settings and checks the result. To try another model without changing Settings, set `STENO_LIVE_CLEANUP_MODEL` to an ID from `steno models`, which brings that model's provider and request settings, and pass that provider's key. Cleanup should turn speech into polished, grammatical English that says what the speaker meant, so the committed cases include wrong prepositions, wrong word forms, broken sentences and misspoken words alongside fillers, pauses, vocabulary and spoken code. The corpus is opt-in and billable:

```sh
STENO_LIVE_CLEANUP=1 STENO_LIVE_CLEANUP_KEY=<cleanup provider key> swift test --filter liveCleanupCorpus
```

Add `STENO_LIVE_CLEANUP_PRINT=1` to print every output. For a Claude model, `STENO_LIVE_CLEANUP_NO_CACHE=1` turns off prompt caching, and `STENO_LIVE_CLEANUP_LATENCY=1 swift test --filter liveCleanupLatency` times uncached requests against a pre-warm followed by a cached request. With the current prompt, caching lowers cost but not latency, so the app doesn't pre-warm. Keep real dictations out of the repository. To test them too, put them in a JSON array outside version control, such as `tmp/cleanup-cases.json`, and set `STENO_LIVE_CLEANUP_CASES` to its path. Each case needs `name` and `raw`. Optional fields are `style`, `vocabulary`, `contains`, `excludes`, `exactExcludes` (case-sensitive), `capitalized`, `question`, `minWords` and `maxWords`.

### Developer audio capture

For accuracy, cleanup and latency work, steno can keep every dictation's audio with a record of what each stage produced. This setting has no UI and is off by default. Turn it on for the installed app, then quit and reopen steno:

```sh
defaults write com.amxv.steno DeveloperSaveDictationAudio -bool true
```

Each dictation that reaches transcription lands in `~/Library/Application Support/steno/developer-recordings/` under a `<date>-<time>-<id>` stem, including one whose transcription or cleanup failed:

- `.m4a` is the upload the transcription model received, with long pauses shortened.
- `-original.m4a` is the untrimmed recording, written only while capture is on.
- `.json` records the app version, target app and formatting style, recording and trimmed seconds, upload size, configured and answering transcription models with any fallback reason or transcription error, raw transcript, dictionary-corrected text and the vocabulary sent to cleanup, cleanup model, custom instructions and outcome with any skip reason, rejected reply or error, the screen terms sent with cleanup and the screenshot's size (never the screenshot), cleaned and delivered text, and the stage timings.

Nothing in this folder is uploaded. steno deletes each capture, audio and record together, 12 hours after it was made, whether or not capture is still on. To turn it off and clear the archive now:

```sh
defaults delete com.amxv.steno DeveloperSaveDictationAudio
rm -rf ~/Library/Application\ Support/steno/developer-recordings
```

### Command line for agents

The steno binary has non-interactive commands for finding captures, re-running cleanup and editing the dictionary. [`AGENTS.md`](AGENTS.md) explains how an agent uses them to triage a reported transcript error.

```sh
STENO=/Applications/steno.app/Contents/MacOS/steno
$STENO captures list [--limit <n>] [--json]
$STENO captures show [latest|<id>] [--json]
$STENO captures rerun [latest|<id>] [--model <id>] [--json]
$STENO cleanup [--style plain|terminal|markdown] [--app <name>] [--model <id>] [--screen-terms <list>] [--instructions <text>] [--json] < transcript.txt
$STENO models [--json]
$STENO screen-context [--app <name>] [--image <path>] [--json]
$STENO dictionary list [--json]
$STENO dictionary add <term> [--sounds-like <phrase>]... [--json]
$STENO dictionary remove <term> [--sounds-like <phrase>]...
$STENO credits [--json]
$STENO credits connect [--json] < session.txt
$STENO credits disconnect
```

`captures show` prints the raw, dictionary-corrected, cleaned and delivered text with the audio paths. `captures rerun` and `cleanup` run the current dictionary, cleanup prompt and saved cleanup model, or the model from `--model` (IDs from `steno models`), and need that provider's key in the Keychain or in `STENO_PROVIDER_KEY`. While screen context is on, `captures rerun` sends the capture's stored screen terms, and `cleanup --screen-terms "a, b"` sends terms of your own; neither has a screenshot. `cleanup --instructions <text>` tries custom instructions in place of the saved ones. `screen-context` prints what a dictation into an app, or the frontmost one, would send as screen context, and `--image` saves its screenshot locally. Dictionary edits take a lock shared with the app, and a running steno reloads them automatically. Set `STENO_DATA_DIR` to run the commands against another folder instead of `~/Library/Application Support/steno`.

`credits` prints the Claude API balance of every API organization your session can read, with grants, expiry dates and month-to-date spend. `credits connect` reads a platform.claude.com `sessionKey` cookie (or a Cookie header containing it) from stdin, checks it and saves it in the Keychain; `credits disconnect` removes it. `STENO_CONSOLE_SESSION` supplies a session for `credits` without the Keychain. The session is never printed.

## License

steno is licensed under the [Apache License, Version 2.0](LICENSE).
