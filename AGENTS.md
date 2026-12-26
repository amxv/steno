# Agent guide

steno is a native Swift macOS menu bar dictation app. `Sources/StenoCore` holds the testable logic, `Sources/Steno` the app and its command line, `Tests/StenoCoreTests` the unit suite and the live cleanup corpus. Build with `just build`, test with `swift test`, install with `just install`. See the Development section of `README.md` for setup.

## Triage a reported transcript error

The user reports a wrong transcript. Find the dictation, decide which stage got it wrong, fix that stage, and reinstall.

### 1. Find the capture

Developer capture must be on. Check with `defaults read com.amxv.steno DeveloperSaveDictationAudio` (prints `1`). If it is off, ask the user before turning it on: run `defaults write com.amxv.steno DeveloperSaveDictationAudio -bool true`, then quit and reopen steno. Only dictations made while it is on are captured, and only the 10 newest captures are kept, each for at most 12 hours.

The `steno` command runs the installed app's binary without the GUI. `steno help` lists every command, `steno help <command>` gives its options and examples, and `steno help triage` summarizes this loop. `just install` and the website installer put the command in `~/.local/bin`; if your shell can't find it, run `~/Applications/steno.app/Contents/MacOS/steno --install-command`, or call that binary directly.

```sh
steno captures list                 # newest first: id, time, app, length, cleanup and delivery outcome, text
steno captures list --limit 5 --json
steno captures show                 # the latest capture; or pass an id, id prefix or file stem
steno captures show <id> --json     # every field, plus recordPath, audioPath and originalAudioPath
```

A capture holds the stages in order:

| Field | Stage |
| --- | --- |
| `rawTranscript` | what the transcription model (ASR) returned |
| `dictionaryCorrected` | after the user's dictionary replaced sound-alikes |
| `cleaned` | what the cleanup model returned (the raw text again if cleanup was skipped) |
| `delivered` | what was pasted |

It also records the models that ran and answered, the fallback reason, `cleanupOutcome` (`completed`, `guardRejected`, `providerError`, `timeout`, `failed`, `disabled`), `cleanupSkippedReason`, `cleanupRejectedOutput` (the reply the text checks refused), `cleanupError`, `transcriptionError` (a failed transcription is captured with its audio), the dictionary `vocabulary` sent to cleanup, the user's `customInstructions`, the `screenTerms` read from the target window and the size of its screenshot (`screenshotWidth`, `screenshotHeight`, `screenshotBytes`; the screenshot itself is never kept), and stage timings. `audioPath` is the trimmed upload the transcription model heard; `originalAudioPath` is the untrimmed recording.

### 2. Decide the layer

Compare the stages for the reported words:

- **Transcription (ASR).** The word is already wrong in `rawTranscript` and listening to `audioPath` shows the user said it clearly. A one-off mishearing of a name or term is best fixed in the dictionary. A systematic problem points at the transcription model, language or silence trimming (`Sources/StenoCore/SilenceTrimmer.swift`, `Sources/StenoCore/Transcriber.swift`). If the error is only in `audioPath` but not `originalAudioPath`, trimming cut speech.
- **Dictionary.** A name, product or jargon term is misspelled in `rawTranscript` and still wrong in `dictionaryCorrected`: add the term with the transcript's spelling as a sound-alike. If the dictionary made a correct word wrong, remove or narrow the offending sound-alike.
- **Cleanup.** `dictionaryCorrected` is fine or fixable, but `cleaned` has bad grammar, a wrong word, a dropped or invented point, kept fillers, wrong formatting for the target app, or ignored a vocabulary term. If `cleanupOutcome` is not `completed`, the raw text was delivered: check `cleanupSkippedReason`, `cleanupRejectedOutput` and `cleanupError`.
- **Custom instructions.** A habit of this one user, such as how they address coding agents or a phrase the speech model keeps mishearing in their voice ("I want you to" heard as "I wanted to"), belongs in their custom instructions, not in the prompt. Save it yourself with `steno instructions` (step 3) rather than asking the user to edit **Settings → Cleanup**. A `customInstructions` value in a capture that caused the error is the layer to fix.
- **Screen context.** `cleaned` turned a word into a name from `screenTerms`, or from the screenshot, that the user didn't say, or missed a term that is in `screenTerms`. The capture keeps the terms but not the screenshot, so `captures rerun` replays the terms alone. Check what steno reads from an app with `steno screen-context --app "<name>" --image /tmp/screen.jpg`; extraction lives in `Sources/StenoCore/ScreenTerms.swift` and `Sources/Steno/ScreenContextCapture.swift`, and the rule in `CleanupPrompt.screenRule`.

### 3. Fix it

**Dictionary words.** Edits go to `~/Library/Application Support/steno/dictionary.json` under a lock shared with the app, and the running app reloads them within moments. No restart is needed.

```sh
steno dictionary list [--json]
steno dictionary add "Wispr Flow" --sounds-like "whisper flow" --sounds-like "swispa flow"
steno dictionary remove "Wispr Flow" --sounds-like "swispa flow"   # one sound-alike
steno dictionary remove "Wispr Flow"                                # the whole entry
```

`add` merges into an existing entry with the same spelling (case-insensitive) and adopts the new capitalization. Sound-alikes replace matching words on every transcript, so avoid common words that would also match correct speech.

**Custom instructions.** The user's own cleanup rules, one per line, live in `settings.json` under the same kind of shared lock, and the running app picks up a change before the next dictation. No restart is needed. Try a wording on the real transcript first, including a sentence where the rule must not apply, then save it:

```sh
echo "raw transcript text" | steno cleanup --app goldengoose --style markdown --instructions "<rules to try>"
steno instructions [--json]                         # the saved rules
steno instructions append "Keep every request to the agent as a request."
steno instructions remove "<a whole rule, or one passage that appears once>"
steno instructions set "<all rules>"                # or pipe them on stdin; `clear` removes all
```

`--instructions` replaces the saved rules for that run, so pass the saved ones plus the new rule to test them together. Keep each rule general and short; the first 2,000 characters are sent with every dictation.

**Cleanup.** The prompt is `Sources/StenoCore/CleanupPrompt.swift`; long transcripts are split by `Sources/StenoCore/CleanupRunner.swift`; `Sources/StenoCore/CleanupGuard.swift` rejects replies that look wrong and falls back to the raw text. The cleanup model is chosen for speed, so keep the prompt compact and prefer a general rule plus a short example over a special case. Keep the prompt's examples different from the corpus cases, so the corpus tests the rule.

Verify a change against the real capture before and after editing. These use the current dictionary, prompt and saved cleanup model, and are billable:

```sh
steno captures rerun [<id>] [--json]   # stored cleaned text next to the current result
echo "raw transcript text" | steno cleanup --style plain --app Notes [--json]
steno models                            # transcription models and cleanup model IDs
steno captures rerun <id> --model glm-5.3-flash   # the same capture on another cleanup model
```

If the saved cleanup model can't fix a class of error that a stronger model in `steno models` does, report that to the user with the latency difference rather than switching their model. `STENO_PROVIDER_KEY` supplies a key without the Keychain, for example `$(ant auth print-credentials --access-token)` for a Claude model.

The installed binary only has the prompt it was built with. To test an uncommitted prompt, run `just build` and use `.build/steno.app/Contents/MacOS/steno` instead.

Then run the live corpus. Committed synthetic cases are in `Tests/StenoCoreTests/LiveCleanupQualityCases.swift` and `LiveCleanupCorpus.swift`; add a synthetic case in the same shape as the reported error, never the user's real words. Real transcripts go in a gitignored JSON file such as `tmp/gg/cleanup-private-cases.json`:

```sh
STENO_LIVE_CLEANUP=1 STENO_LIVE_CLEANUP_PRINT=1 \
STENO_LIVE_CLEANUP_KEY=$(security find-generic-password -s com.amxv.steno.provider-key -a deepinfra -w login.keychain-db) \
STENO_LIVE_CLEANUP_CASES=tmp/gg/cleanup-private-cases.json \
swift test --filter liveCleanupCorpus
```

All committed cases must pass. Report the private results before and after. Add `STENO_LIVE_CLEANUP_MODEL=<id from steno models>` (with that provider's key) to measure another model. For latency work on Claude models, `STENO_LIVE_CLEANUP_LATENCY=1 swift test --filter liveCleanupLatency` compares uncached requests with pre-warmed cached ones (measured: no latency difference at the current prompt size, so caching is kept for cost and the app doesn't pre-warm). The cached prefix is `CleanupPrompt.instructions`; keep anything that varies per request in `CleanupPrompt.destination`, or every request misses the cache.

### 4. Reinstall

Run `swift test` and `just build`, then `just install`. It builds the checkout, replaces `~/Applications/steno.app`, quits steno, waits for the old process to exit and opens the new build. Confirm with `steno --version`. A dictation in progress is lost, so check the user isn't dictating. An install in `/Applications` or `~/.local/bin` from before 0.6.1 moves to `~/Applications` with it.

## Run a test copy

The user dictates while you work, so never launch, replace or quit their steno to try something. Run a test copy beside it:

```sh
just test-app                                             # builds .build/test/steno.app
steno_test=.build/test/steno.app/Contents/MacOS/steno
STENO_PROVIDER_KEY=<key> $steno_test                      # run it with gg_process or in the background
$steno_test press dictation                               # start, and again to stop
$steno_test press state                                   # what it is doing
$steno_test press quit
```

A build is the user's steno only with the bundle identifier `com.amxv.steno`. Every other build is a test copy, so there is nothing to remember to set. `Sources/StenoCore/Places.swift` holds the rule. A test copy:

- keeps settings, dictionary, history, captures, recordings, clips and downloads in `steno-test-data` beside the app. Delete that folder to start fresh. `settings.json` in its `support` folder can point a provider at `http://127.0.0.1`.
- has no shortcut and no Esc. `steno press` stands in for them (`steno help press`), and `steno record` works too when you run it with the copy's binary.
- hears the bundled test recording. It never mutes the sound, and never opens the microphone. Only to try a screen recording with your voice, start it with `open -n -g --env STENO_TEST_MICROPHONE=1 --env STENO_PROVIDER_KEY=<key> .build/test/steno.app`, and ask the user first: that opens the real one, and macOS asks them for both permissions. Started from a shell, macOS would look at the permissions of the terminal or agent app instead. Afterwards run `tccutil reset All com.amxv.steno.test`.
- copies to a clipboard of its own and never pastes. Read what it heard in its `history.json`.
- never opens the Keychain, launches at login, asks for a permission or comes to the front, and shows **test** in the menu bar.
- shows its indicator, and films the screen, on the Mac's built-in display, so the user can go on working on an external one. Without a built-in display, or with the lid closed, it uses the active one and sits above the user's indicator. The **test** icon is in the menu bar of every display, because macOS puts it there.

`just test-copies` works two of them at once and checks that they leave each other and the user's steno alone. It also opens one at a stand-in for the old place and checks that it moves, and updates one while it is open and working. Run it after you change anything two copies could share, and send every new file or shared resource through `Places`.

The shortcut, pasting, the microphone, system audio, muting and macOS permissions can only be tried in the installed app. Ask the user first. `.build/steno.app` from `just build` has the user's identifier: use it for commands, never launch it as an app. Don't stop a copy with `pkill steno`, which also ends the user's.

## Update the running app

After landing changes on main, run `just install` from the main checkout so the user runs them. It is the only step: it builds, installs to `~/Applications/steno.app` and relaunches steno. It fails with a message if `~/Applications` isn't writable, something else is at that path or the new build doesn't start.

## The move to ~/Applications

steno lived in `/Applications` up to 0.6.0 and in `~/.local/bin` before 0.3. `docs/public/install.sh` ships in the app as its updater, and its move (`adopt` and `settle`) is the only code that knows those places, with `Sources/StenoCore/MoveHome.swift`, which decides when the app asks for it with `install.sh --move`. The daily update does the same with steno closed.

- One atomic swap puts the bundle in the new place and a link in the old one, so there is a working steno at every moment and the Dock and the login item can follow the folder. Where a swap isn't possible, it copies first.
- The link stays while a steno still runs from the old path or launchd still has the job loaded from there. It also marks the move as unfinished: every step can be repeated, and the next run finishes it.
- A bundle from 0.6.0 or earlier is replaced and never moved, because its own updater only works at the old place. For the same reason the installer refuses such a release, so publish a release before its installer reaches the website.

To run the move on anything but the user's install, set both `HOME` and `STENO_APPLICATIONS_DIR` to temporary folders, as the tests do. `HOME` alone is not enough: the script would take the real `/Applications/steno.app`. A test copy never moves unless both are set.

## Updating an open steno

macOS looks up the file a process runs from before it lets it use the microphone, the screen or Accessibility. When the file is deleted the lookup fails, and a recording is silent without an error. That broke dictation after every update up to 0.6.1. Moving the file is fine.

- An installer puts a release in place with that release's own `steno --exchange-update`. It keeps a bundle something still runs from beside the new one, as `.steno-replaced-*.app`. So the fix also covers updates run by the scripts of older releases. steno and every update remove such bundles once nothing uses them.
- `Sources/Steno/UpdateRestart.swift` brings an open steno to the new version once it is idle. The new version loads everything, asks over the control socket to take over, listens for the shortcut and waits for the instance lock. Only a yes makes the old one quit, so there is always a steno that works. Add anything that must not be interrupted to `AppDelegate.isIdle`.
- Never delete or replace the files of a running steno in another way, and never judge this by a test copy's recording: it hears a file. Ask macOS instead, as the tests do: `codesign --verify +<pid>` fails for a process whose files are gone.
- steno doesn't treat digital silence as an error, because it can have other causes, such as a muted microphone. Before it records, it checks for its own files instead.

## Change the screen recorder

`scripts/kine.sh` pins one release of [kinescope](https://github.com/amxv/kinescope) by version and SHA-256. Capture, flicker detection and `timeline.json` belong there; the shortcut, speech, click names and clipboard belong here. `Sources/Steno/ScreenRecorder.swift` starts kine and reads its events, `Sources/StenoCore/RecorderControl.swift` switches its microphone during a recording, and `Sources/StenoCore/Clip.swift` reads the clip.

Try an unreleased kine with `STENO_KINE=/path/to/kine just install`. To take a new release, change both values in `scripts/kine.sh`, run `swift test`, and record once with the installed app.

## Rules

- Never commit the user's transcripts, audio or dictionary. Captures stay on this Mac.
- When testing commands with a build that has the user's identifier, set `STENO_DATA_DIR` to a temporary folder so `captures` and `dictionary` read and write there instead of the user's data. It isolates only commands, not the app. For the app, run a test copy.
- Run `bun run check` in `docs/` after changing the docs site.

## Changelog

`CHANGELOG.md` lists released versions only. Never add an "Unreleased" section, and do not edit `CHANGELOG.md` in feature or fix branches. The entry for each version is written when that version is released.
