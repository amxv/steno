---
title: Files, settings and captures
description: Every file steno keeps, Keychain items, developer captures and the Claude balance.
order: 11
category: Reference
---

## Support folder

`~/Library/Application Support/steno`:

| File | Holds |
| --- | --- |
| `settings.json` | Every setting, including providers, models, the shortcut and custom instructions (`cleanup.customInstructions`). |
| `dictionary.json` | Dictionary terms and sound-alikes. |
| `history.json` | Up to 50 delivered dictations: raw and final text, app, date and length. |
| `usage.jsonl` | One line per billed request: date, provider, model, audio seconds or tokens and any reported cost, no text. Kept 60 days. |
| `prices.json` | DeepInfra's published prices, cached. |
| `console-credits.json` | The last Claude balance read, shown with its age after a relaunch. Removed by **Disconnect**. |
| `*.lock` | Locks shared by the app and the command line, so neither overwrites the other's edit. |
| `developer-recordings/` | Developer captures, when on. |

The app watches this folder and reloads settings and the dictionary when another process, such as `steno instructions` or `steno dictionary`, saves them.

Audio messages, from the audio shortcut or `steno record`, are saved in `~/Music/steno`. Only the ten newest are kept; saving another deletes the oldest. Dictation recordings live in the temporary `steno-dictations` folder only until delivery or cancellation. Each running steno has a locked folder of its own in it, and deletes only what a crash left behind. A cancelled one stays in memory only, for 30 seconds, for **Recover Cancelled Dictation**. A failed one is kept for **Retry** until the next recording or quit.

## Keychain

| Service | Account | Holds |
| --- | --- | --- |
| `com.amxv.steno.provider-key` | the provider ID, such as `deepinfra` or `anthropic` | Provider API keys. |
| `com.amxv.steno.console-session` | | The platform.claude.com session for the balance. |

Keys and the session never appear in files, captures or logs.

## Developer captures

For accuracy, cleanup and latency work, steno can keep each dictation's audio and a record of every stage. There is no setting in the app. Turn it on, then quit and reopen steno:

```sh
defaults write com.amxv.steno DeveloperSaveDictationAudio -bool true
```

Each dictation that reaches transcription is saved in `developer-recordings/` as `<date>-<time>-<id>`:

- `.m4a`: the audio the speech model received, pauses shortened.
- `-original.m4a`: the untrimmed recording.
- `.json`: app version, destination app and style, recording length, upload size, the transcription models that ran and any fallback reason or error, the raw transcript, the dictionary-corrected text and vocabulary, the cleanup model, custom instructions, outcome and any skip reason, rejected reply or error, the screen terms and the screenshot's size (never the screenshot), the cleaned and delivered text, and stage timings.

steno keeps only the ten newest captures, each for at most 12 hours, and never uploads them. To turn capture off and clear them now:

```sh
defaults delete com.amxv.steno DeveloperSaveDictationAudio
rm -rf ~/Library/Application\ Support/steno/developer-recordings
```

## Claude API balance

The balance refreshes at launch, every 30 minutes, when you open the steno menu (at most once every few seconds) and when you open **Settings → Usage** if the last reading is over two minutes old. Below the balance, the pane lists each unexpired grant with what's left, the products it covers and its expiry in UTC, and **Spent this month (UTC)**. The total is the Console's figure, which can differ from the sum of the grants.

A dimmed balance couldn't be refreshed or is over an hour old; a dash means there's no reading yet. After the Console rejects the session steno stops refreshing until you reconnect or click refresh; after rate limiting it waits 15 minutes. These are undocumented Console endpoints: if their replies change shape, steno says so rather than showing a wrong amount.
