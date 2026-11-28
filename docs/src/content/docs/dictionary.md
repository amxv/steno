---
title: Dictionary
description: Teach steno a spelling and the phrases its transcription model confuses with it.
order: 4
category: Guides
---

## Add a term

Choose **Add Word…** from the waveform menu, or open **Settings → Dictionary**. Enter the spelling you want under **Correct spelling**. In **Sounds like**, put each observed mishearing on a separate line. Save to use the entry on the next dictation.

For example, enter `Quorvex` as the term and `core vex` as a variant. “Restart the core vex service” becomes “Restart the Quorvex service” even with cleanup disabled. In the Dictionary pane, double-click an entry to edit it, or select it and click **−** to delete it.

## How the two corrections work

After transcription, a local pass replaces listed variants and normalizes the term's own capitalization. It matches whole words or phrases case-insensitively and gives longer matches priority. If a short variant occurs inside a longer word, that word stays intact.

When cleanup is enabled, steno also sends up to 500 dictionary terms as vocabulary. The cleanup model can recognize a similar-sounding word even if you have never listed that variant. Add a **Sounds like** entry for spellings you want applied deterministically. A one-word term of six or more letters also matches when the transcript splits it into words, so "paper trail" becomes Papertrail without an entry. Speech transcription requests contain no dictionary terms.
