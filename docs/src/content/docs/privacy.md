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
- **During cleanup**, the cleanup provider receives the corrected transcript, destination app name, formatting guidance, up to 500 dictionary terms and your custom instructions. With **Use screen context** on, the default, it also receives screen context from the window you dictated into: a screenshot of that window, scaled to 1280 pixels on its long edge, and up to 150 names and terms read from it. Claude models receive both; DeepInfra models receive only the names and terms. A long transcript goes out as several concurrent requests, one per part, each carrying the same guidance, terms and screen context. Turning cleanup off skips this request. Provider retention and billing depend on the service you choose.
- **With the Claude API balance connected**, steno sends your platform.claude.com session cookie to `platform.claude.com` only, in read-only requests for your organizations, each API organization's prepaid credits and its month-to-date spend. This happens at launch, every 30 minutes after that, each time you open the steno menu (at most once every few seconds) and when you open the **Usage** pane. steno never sends this cookie anywhere else, follows no redirects and keeps no other cookies. Without a connected session, steno makes none of these requests.

For paste decisions, steno checks accessibility roles and the presence of editing attributes. The hotkey recognizer runs locally.

## Screen context

When you start recording with screen context on, steno reads the frontmost app's focused window while you speak: its text through Accessibility, and a screenshot through ScreenCaptureKit if you allowed **Screen Recording** in **Settings → Permissions**. Without Screen Recording, cleanup receives only the names and terms. steno reads only that one window. It skips everything when a password field has focus, never reads the value of a password field, and never reads password managers (1Password, Bitwarden, LastPass, Passwords, Keychain Access) or System Settings. The context always comes from the window focused when you started recording, even if you stop in another app. The screenshot and the window's text stay in memory for that one dictation and are never written to disk, history or logs. To stop sending screen context, turn off **Use screen context** in **Settings → Cleanup**; cleanup then receives exactly what it did before.

## Local files and keys

The **steno** folder in your user Library's **Application Support** contains `settings.json`, `dictionary.json` and `history.json`. History holds up to 50 delivered transcripts, including the raw text, final text, app name, date and recording duration. Choose **Recent → Clear History** to remove those entries. `usage.jsonl` records each billed request for the **Usage** pane: date, provider, model, audio seconds and the number of words transcribed or token counts, and any cost the provider reported, with no transcript text. Entries older than 60 days are dropped. `prices.json` caches the per-model prices DeepInfra publishes.

API keys live in the login Keychain under the service `com.amxv.steno.provider-key`, with a separate account per provider. A connected Claude Console session lives under the service `com.amxv.steno.console-session`. Keys and the session stay out of settings, usage records, developer captures and timing logs. `console-credits.json` keeps the last balance read, with organization names, grant amounts and expiry dates, so a relaunch can show it marked with its age. **Disconnect** in the **Usage** pane removes the session and that file. The timing log records sizes, durations, the model that answered and the delivery outcome.

Audio lives in the temporary `steno-recordings` folder while needed. Successful transcription or cancellation deletes the file. A failed transcription retains it for retry until success, a new recording or quit. Startup clears stale temporary recordings. The clipboard keeps the delivered text independently of local history.
