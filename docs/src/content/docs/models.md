---
title: Models and providers
description: Choose speech and cleanup models, test endpoints and configure a fallback.
order: 3
category: Guides
---

## Default roles

| Role | DeepInfra model | When it runs |
| --- | --- | --- |
| Transcription | `nvidia/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B` | Receives the recording when you stop. |
| Fallback transcription | `openai/whisper-large-v3-turbo` | Races a slow or failing primary when enabled. |
| Cleanup | `claude-sonnet-5-5` on Anthropic | Edits the dictionary-corrected transcript for the destination app. Without an Anthropic key, `zai-org/GLM-5.3-Flash` on DeepInfra. |

**Settings → Transcription** lists these DeepInfra models, one click each: Nemotron 3.5 Transcribe (default), Nemotron 3.5 ASR Streaming 0.6B, Qwen3 ASR 1.7B and 0.6B, and Whisper Large v3 and v3 Turbo. **Custom…** takes any provider and model ID.

Installs that still had the earlier default, `Qwen/Qwen3-ASR-1.7B`, move to the new transcription default when they update. A model you picked yourself is kept, and Qwen stays in the model menu.

In Settings, the **Transcription** and **Cleanup** panes give each role a model menu and a **Test** button. Picking a listed model takes one click. **Custom…** shows a provider picker and an editable model ID; use the exact ID your provider accepts. A transcription test sends the bundled speech clip to the selected model. A cleanup test sends a fixed sample for editing.

## Cleanup models

**Settings → Cleanup** lists DeepInfra and Anthropic models. Picking one also sets the request parameters and timeout it was tested with, for example turning off reasoning so replies stay fast. The default is Claude Sonnet 5.5, the least expensive Claude model that passed every check in steno's cleanup tests. Until you add an Anthropic key, cleanup uses GLM 5.3 Flash on DeepInfra, which also passed them. Nemotron 3.5 Lightning is the fastest choice but misses more grammar fixes.

| Provider | Models |
| --- | --- |
| DeepInfra | Nemotron 3.5 Lightning, GLM 5.3 Flash, GLM 5.3, DeepSeek V4.1 Flash 1017, DeepSeek V4 Flash 0423, Inkling 2 Small, Inkling 2 Mini, Nemotron 3.5 Super VL, Nemotron 3 Ultra, Kimi K3.1 Pro, MiMo V2.6 Flash, MiMo V2.6 Pro |
| Anthropic | Claude Opus 5.5, Claude Opus 5.5 Fast, Claude Sonnet 5.5, Claude Haiku 5.5 |

Claude models run at low effort with the lightest thinking each model allows: adaptive on Opus 5.5, `between_tools` on Sonnet 5.5 and off on Haiku 5.5. Opus 5.5 Fast adds fast mode, which Anthropic bills at a higher rate. steno marks its fixed cleanup instructions for Anthropic's prompt cache, so dictations a few minutes apart read them at a tenth of the input price or less. Picking a Claude model adds the Anthropic provider. Open **Settings → Providers**, click **Edit…** next to Anthropic and paste an API key from the [Claude Console](https://platform.claude.com/settings/keys).

## Usage and cost

**Settings → Usage** predicts the monthly cost of DeepInfra speech-to-text, DeepInfra cleanup and Anthropic cleanup separately, with a chart of daily spending. It scales the spending of the last 7 days to 30 days, or of the time since steno started counting when that is shorter, and says which period it used. Speech is priced from the audio uploaded, including the short connection check at the start of each recording, at the prices DeepInfra publishes. DeepInfra cleanup uses the cost DeepInfra reports for each request. Anthropic cleanup uses Anthropic's published token prices, including prompt cache writes and reads and the fast mode premium. The figures are estimates; your provider's billing page is authoritative.

**What other models would cost** reprices your own usage from the same period on every model in the menus. Switch between **Speech-to-text**, which uses your minutes of audio at each model's per-second price, and **Cleanup**, which uses your cleanup tokens at each model's token prices, including Anthropic's prompt cache and the fast mode premium. Your current model is highlighted. Other models count tokens differently and some think before replying, so figures for models you haven't used are estimates.

## Claude API balance

**Settings → Usage** can show the Claude API balance left in your Claude Console organization, at the top of the pane and as a **Claude API balance** row in the steno menu. This is your prepaid API credit balance at [platform.claude.com](https://platform.claude.com/settings/billing), including credit bought in the Console and promotional or subscription credit grants, not a Claude subscription's chat or Claude Code limits. It is optional; until you connect a session, steno shows and requests nothing.

The Console has no API key for billing, so steno uses your signed-in browser session. Click **Connect…** in the **Usage** pane, sign in at platform.claude.com, open the browser's developer tools, find the `sessionKey` cookie for platform.claude.com and paste its value. steno checks it against the Console before saving it in your login Keychain. The session key opens your Claude account, so keep it private. Signing out of the Console ends the session; the pane then shows **Session expired** and steno keeps the last balance it read until you connect a fresh one.

steno reads every API organization the session can see and shows the one holding the most credit. With several, pick another in the **Organization** menu. Below the balance it lists each unexpired grant with what is left, the products it applies to and its expiry date in UTC, soonest first. Grants that expired are dropped. The total is the balance the Console reports, which can differ from the sum of the grants. **Spent this month (UTC)** shows the Console's month-to-date spend, or **Unavailable** when that report fails.

The balance refreshes at launch, every 30 minutes and whenever you open the steno menu. The menu opens at once with the last reading, and its balance row updates in place when the new one arrives; reopening it within a few seconds sends no second request. Opening the pane refreshes a reading over two minutes old, and the refresh button reads it at once. After the Console rejects the session, steno stops refreshing on its own until you reconnect or press refresh, and after rate limiting it waits 15 minutes. A balance that couldn't be refreshed, or is over an hour old, is dimmed, and the pane says why. A dash means steno has no reading yet, which is different from a balance of $0.00. The menu bar shows only the steno icon. These are undocumented Console endpoints and may change; if the reply changes shape, steno says the Console format changed instead of showing a wrong amount.

## Add or change a provider

In the **Providers** pane, click **Add Provider…**. Enter a name, the OpenAI-compatible base URL and an API key. **Add Anthropic…** adds the Claude API, used for cleanup only. Include the API prefix, for example `https://api.deepinfra.com/v1/openai`. steno appends `audio/transcriptions` for speech or `chat/completions` for cleanup. HTTPS is required except for HTTP on localhost or a loopback IP.

Save, then select that provider for the desired role. **Edit…** lets you change the name, URL or key. A blank key field keeps the saved key. Endpoint and credential changes apply to subsequent requests. To delete a provider, first move each role that uses it to another provider or turn off its fallback assignment. Deleting the provider removes its saved key.

## Slow and stalled models

At recording start, steno sends its bundled clip to the primary. This small billable request opens a connection and checks whether the model is responding. The recorded speech stays local until stop. With a healthy probe, the primary gets a three-second head start by default. A probe still pending after two seconds, or a failed probe, can start both uploads together. An ordinary primary failure starts the fallback immediately. A rejected primary key surfaces an error.

The first successful model supplies the transcript. The losing upload is cancelled. The overall transcription deadline is 45 seconds. Turn off **Use a fallback model** to use only the primary for your recording. The connection probe still runs.

## Cleanup and extra parameters

Toggle **Clean up transcriptions** in the **Cleanup** pane. Cleanup turns speech into polished, grammatical written English that says what you meant. It joins fragments that pauses split off, removes fillers, false starts and accidental repeats, fixes grammar, prepositions, word forms, tangled sentences and misspoken words, and fixes punctuation, capitalization, homophones and misheard names. It keeps every point you made, in order, never adds facts and never summarizes. It also types spoken paths and commands literally. It receives formatting guidance for the app active at stop. If it times out, fails or returns text rejected by the content checks, delivery uses the dictionary-corrected transcript.

A dictation longer than about 120 words is split at sentence ends into parts that are cleaned at the same time, so long dictations finish sooner. Each part has its own content checks. A rejected part is delivered as transcribed, and the rest stay cleaned.

### Custom instructions

**Custom instructions** in the **Cleanup** pane holds rules in your own words that cleanup follows for every dictation, such as how you address the agents you dictate to or words the speech model keeps getting wrong in your voice. steno adds them to every cleanup request, after its own rules; where one conflicts with steno's rules, yours wins. Leave the field empty to send none. Only the first 2,000 characters are sent. For example, someone who dictates prompts for coding agents might write:

> I dictate prompts and requests for coding agents. Keep every request to the agent as a request; never rewrite it as something I will do ("Send an agent" stays "Send an agent", never "I'll send an agent"). The speech model often hears "I want you to" as "I wanted to". Unless the sentence clearly describes something in the past, "I wanted to" means "I want you to".

### Screen context

**Use screen context**, on by default in the **Cleanup** pane, sends cleanup what is on screen in the window focused when you start recording, so it spells names, identifiers and product names the way they appear there. That is usually the window you dictate into. To give cleanup another window, start recording there and switch to the destination before you stop: the paste and its formatting follow the app at stop, the screen context stays with the window you started in. steno reads that window while you speak: up to 150 names and terms from its accessibility tree, such as `check:all`, `premier_caterpillar` or "Sonnet 5.5", and a screenshot scaled to 1280 pixels on its long edge. The screenshot needs **Screen Recording** in **Settings → Permissions**; without it, cleanup receives only the names and terms. Cleanup never waits for screen context: whatever is ready when cleanup starts goes with the transcript, usually all of it. The model changes a word to a screen term only when it sounds like that term, and keeps names that aren't on screen as you said them.

Claude models receive the screenshot and the terms. DeepInfra models receive only the terms. The screenshot adds about 1,300 to 1,500 input tokens and about half a second of cleanup time; with Claude Sonnet 5.5 that is roughly $3 more per 1,000 dictations. Turn the setting off and cleanup receives exactly the request it did before. [Privacy and storage](/docs/privacy#screen-context) lists what steno reads and skips.

**Extra parameters** in the **Cleanup** pane is a JSON object merged into the cleanup request. DeepInfra defaults to `{"reasoning_effort":"none"}`. Use `{}` if your provider rejects that field. steno controls the model, messages, temperature, token limit and streaming fields.
