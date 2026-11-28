---
title: Models and providers
description: Choose speech and cleanup models, test endpoints and configure a fallback.
order: 3
category: Guides
---

## Default roles

| Role | DeepInfra model | When it runs |
| --- | --- | --- |
| Transcription | `Qwen/Qwen3-ASR-1.7B` | Receives the recording when you stop. |
| Fallback transcription | `openai/whisper-large-v3-turbo` | Races a slow or failing primary when enabled. |
| Cleanup | `nvidia/NVIDIA-Nemotron-3.5-Lightning` | Edits the dictionary-corrected transcript for the destination app. |

In Settings, the **Transcription** and **Cleanup** panes give each role a provider picker, an editable model ID and a **Test** button. For DeepInfra, the model menu includes known IDs. Use the exact ID your provider accepts. A transcription test sends the bundled speech clip to the selected model. A cleanup test sends a fixed sample for editing.

## Add or change a provider

In the **Providers** pane, click **Add Provider…**. Enter a name, the OpenAI-compatible base URL and an API key. Include the API prefix, for example `https://api.deepinfra.com/v1/openai`. steno appends `audio/transcriptions` for speech or `chat/completions` for cleanup. HTTPS is required except for HTTP on localhost or a loopback IP.

Save, then select that provider for the desired role. **Edit…** lets you change the name, URL or key. A blank key field keeps the saved key. Endpoint and credential changes apply to subsequent requests. To delete a provider, first move each role that uses it to another provider or turn off its fallback assignment. Deleting the provider removes its saved key.

## Slow and stalled models

At recording start, steno sends its bundled clip to the primary. This small billable request opens a connection and checks whether the model is responding. The recorded speech stays local until stop. With a healthy probe, the primary gets a three-second head start by default. A probe still pending after two seconds, or a failed probe, can start both uploads together. An ordinary primary failure starts the fallback immediately. A rejected primary key surfaces an error.

The first successful model supplies the transcript. The losing upload is cancelled. The overall transcription deadline is 45 seconds. Turn off **Use a fallback model** to use only the primary for your recording. The connection probe still runs.

## Cleanup and extra parameters

Toggle **Clean up transcriptions** in the **Cleanup** pane. Cleanup turns speech into flowing written text. It joins fragments that pauses split off, removes fillers, false starts and accidental repeats, and fixes punctuation, capitalization, homophones and misheard names. It keeps your meaning and every point you made, and it never summarizes. It also types spoken paths and commands literally. It receives formatting guidance for the app active at stop. If it times out, fails or returns text rejected by the content checks, delivery uses the dictionary-corrected transcript.

A dictation longer than about 120 words is split at sentence ends into parts that are cleaned at the same time, so long dictations finish sooner. Each part has its own content checks. A rejected part is delivered as transcribed, and the rest stay cleaned.

**Extra parameters** in the **Cleanup** pane is a JSON object merged into the cleanup request. DeepInfra defaults to `{"reasoning_effort":"none"}`. Use `{}` if your provider rejects that field. steno controls the model, messages, temperature, token limit and streaming fields.
