---
title: Privacy and storage
description: See which requests carry audio or text and how long local files are kept.
order: 5
category: Operations
---

## What leaves the Mac

- The installer and daily updater request release metadata and app downloads from GitHub. These requests run separately from dictation.
- **At start**, the primary transcription provider receives a short speech clip bundled with steno as a connection and availability check. If cleanup uses a separate provider, steno also sends an authenticated models request there to open its connection.
- **At stop**, the selected transcription provider receives the recorded audio as an M4A upload, with pauses longer than one and a half seconds shortened. With fallback enabled, the configured fallback provider can receive the same audio. Cancelling a request cannot recall bytes that already reached a provider.
- **During cleanup**, the cleanup provider receives the corrected transcript, destination app name, formatting guidance and up to 500 dictionary terms. A long transcript goes out as several concurrent requests, one per part, each carrying the same guidance and terms. Turning cleanup off skips this request. Provider retention and billing depend on the service you choose.

For paste decisions, steno checks accessibility roles and the presence of editing attributes. It does not read the document, selected text or screen contents. The hotkey recognizer runs locally.

## Local files and keys

The **steno** folder in your user Library's **Application Support** contains `settings.json`, `dictionary.json` and `history.json`. History holds up to 50 delivered transcripts, including the raw text, final text, app name, date and recording duration. Choose **Recent → Clear History** to remove those entries. `usage.jsonl` records each billed request for the **Usage** pane: date, provider, model, audio seconds and the number of words transcribed or token counts, and any cost the provider reported, with no transcript text. Entries older than 60 days are dropped. `prices.json` caches the per-model prices DeepInfra publishes.

API keys live in the login Keychain under the service `com.amxv.steno.provider-key`, with a separate account per provider. Keys stay out of settings and timing logs. The timing log records sizes, durations, the model that answered and the delivery outcome.

Audio lives in the temporary `steno-recordings` folder while needed. Successful transcription or cancellation deletes the file. A failed transcription retains it for retry until success, a new recording or quit. Startup clears stale temporary recordings. The clipboard keeps the delivered text independently of local history.
