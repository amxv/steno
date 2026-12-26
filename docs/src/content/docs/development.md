---
title: Development
description: Build, test and release steno from source, and measure cleanup quality.
order: 13
category: Reference
---

## Build and install

You need Xcode 27.3 (Swift 6.4.4) and `just` (`brew install just`).

```sh
just setup-signing     # once: a local signing identity in a dedicated keychain
just build             # the signed app at .build/steno.app
swift test             # the unit suite
just install           # build, replace ~/Applications/steno.app, add the steno command, relaunch
```

`just install` quits the running steno, so a dictation in progress is lost. `just install-no-launch` installs without opening it. To try a change without touching the steno you use, run `just test-app` and start `.build/test/steno.app/Contents/MacOS/steno`. Any build whose bundle identifier isn't `com.amxv.steno` is a test copy: it keeps its files beside the app, listens to a test recording instead of the microphone, and has no shortcut. `steno help press` shows how to work it, and [`AGENTS.md`](https://github.com/amxv/steno/blob/main/AGENTS.md) what it leaves alone. `just test-copies` runs two at once and checks that they don't disturb each other or your steno, that a copy opened at the old place moves, and that an open copy survives an update and restarts.

## The screen recorder

steno records the screen with [kine](https://github.com/amxv/kinescope), a separate program. The build downloads the exact release named in `scripts/kine.sh`, checks its SHA-256, and puts it in the app's `Contents/Helpers`.

To try a kine you built yourself, run `STENO_KINE=/path/to/kine just install`. `just release` accepts only the pinned one.

## Release

On Apple silicon, with the same signing keychain as the previous release, run `just release`. The ZIP and its SHA-256 file are in `.build/release/`. Tag the GitHub release with the app's version prefixed by `v`. After `just release`, `python3 Tests/Installer/release_install.py` runs the website installer, `just install` and the move from `/Applications` against that build. It uses a temporary home and starts from the published 0.6.0, which it downloads once with `gh`. It takes about 20 minutes, most of it for stopping the move before every command it runs.

## Cleanup corpus

The live cleanup corpus sends each case in `Tests/StenoCoreTests` to the cleanup model in your saved settings and checks the result. It is opt-in and billable:

```sh
STENO_LIVE_CLEANUP=1 STENO_LIVE_CLEANUP_KEY=<provider key> swift test --filter liveCleanupCorpus
```

| Variable | Effect |
| --- | --- |
| `STENO_LIVE_CLEANUP_MODEL` | A model ID from `steno models`, with its provider and settings, in place of the saved one. |
| `STENO_LIVE_CLEANUP_PRINT=1` | Print every output. |
| `STENO_LIVE_CLEANUP_CASES` | A JSON file of your own cases, kept outside the repository. |
| `STENO_LIVE_CLEANUP_NO_CACHE=1` | Turn off Anthropic prompt caching. |
| `STENO_LIVE_CLEANUP_LATENCY=1` | With `--filter liveCleanupLatency`, compare cached and uncached requests. |

A case needs `name` and `raw`, and can add `style`, `vocabulary`, `contains`, `excludes`, `exactExcludes` (case-sensitive), `capitalized`, `question`, `minWords`, `maxWords`, `screenTerms` and `instructions`. Saved custom instructions never apply to the corpus; a case brings its own. Keep real dictations out of the repository.
