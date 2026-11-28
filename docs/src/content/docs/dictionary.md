---
title: Dictionary
description: Teach steno how to spell a name or term, and what the speech model mishears it as.
order: 4
category: Guides
---

## Add a word

Choose **Add Word…** from the waveform menu, or open **Settings → Dictionary**. Type the spelling you want under **Correct spelling**, and under **Sounds like** each way the speech model has misheard it, one per line. It applies from your next dictation.

For example, `Quorvex` with the sound-alike `core vex` turns "restart the core vex service" into "Restart the Quorvex service", even with cleanup off. Double-click an entry to edit it, or select it and click **−** to delete it.

## How it's used

- **Sound-alikes are replaced exactly**, as whole words, before cleanup. Avoid common words that you also say on purpose.
- **Every term also goes to cleanup**, which recognizes other near-misses you haven't listed. A single word of six or more letters also matches when the speech model splits it, so "paper trail" becomes Papertrail without a sound-alike.

Agents can edit the dictionary with `steno dictionary`; see [Agents and the command line](/docs/agents).
