---
title: Models and providers
description: Choose speech and cleanup models, add providers, and follow usage, cost and your Claude balance.
order: 5
category: Guides
---

## Defaults

| Role | Model | Provider |
| --- | --- | --- |
| Transcription | Nemotron 3.5 Transcribe | DeepInfra |
| Fallback transcription | Whisper Large v3 Turbo | DeepInfra |
| Cleanup | Claude Sonnet 5.5 (GLM 5.3 Flash until you add an Anthropic key) | Anthropic |

Pick another model from the menu in **Settings → Transcription** or **Settings → Cleanup**, then click **Test**. Each listed model comes with the settings it was tested with. **Custom…** takes any model ID from any provider you've added.

## Choosing a cleanup model

Claude Sonnet 5.5 is the default: the least expensive Claude model that passes all of steno's cleanup checks. Claude Opus 5.5 Fast has the steadiest response times, at about four times the price. GLM 5.3 Flash on DeepInfra also passes the checks and needs only your DeepInfra key. Nemotron 3.5 Lightning is the fastest of all but misses more grammar fixes. The full list is in [How cleanup works](/docs/cleanup-internals#models).

## Fallback transcription

With **Use a fallback model** on, steno sends your recording to the fallback too if the primary is slow or fails, and uses whichever answers first. Turn it off to send audio only to the primary.

## Add a provider

In **Settings → Providers**, click **Add Provider…** and enter a name, an OpenAI-compatible base URL including the API prefix (for example `https://api.deepinfra.com/v1/openai`) and a key. **Add Anthropic…** adds the Claude API, which steno uses for cleanup only. Then pick the provider for a role. To delete a provider, first move every role off it.

## Usage and cost

**Settings → Usage** estimates your monthly cost for transcription and cleanup from the last seven days, with a chart of daily spending. **What other models would cost** reprices your own usage on every model in the menus. The figures are estimates; your provider's billing page is authoritative.

## Claude API balance

steno can show the prepaid credit left in your Claude Console organization, in **Settings → Usage** and as a row in the steno menu. This is API credit, not a Claude subscription's limits. The Console has no API key for billing, so steno uses your browser session:

1. Click **Connect…** in **Settings → Usage**.
2. Sign in at platform.claude.com, open the browser's developer tools and copy the value of the `sessionKey` cookie.
3. Paste it. steno checks it and keeps it in your login Keychain.

The session opens your Claude account, so keep it private. **Disconnect** removes it. With several organizations, pick one in the **Organization** menu. Refresh behavior and the details shown are in [Files, settings and captures](/docs/files#claude-api-balance).
