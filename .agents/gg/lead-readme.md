# steno lead overlay

## Dictation quality feedback loop (user decision, 2026-11-28)

The user will report transcript errors ("look at the latest transcript", "these words came out wrong"). Treat each report as a fix-at-the-right-layer task:

1. Have an agent pull the matching developer capture (audio, raw transcript, dictionary-corrected text, cleaned text, timings) from the developer capture store via the steno CLI/developer tooling, not by guessing.
2. Decide the layer before changing anything:
   - Raw transcript already wrong (ASR misheard): fix at transcription (model, audio trimming, recording) or add a dictionary entry/sound-alike. Do not paper over it in the cleanup prompt.
   - Raw transcript right but cleaned text wrong: fix the cleanup prompt/runner.
   - Proper nouns and project vocabulary: add to the user's dictionary programmatically via the CLI.
3. Add the case to the private cleanup cases (tmp/gg/cleanup-private-cases.json, gitignored) when it is a cleanup issue; never commit the user's real transcripts.
4. After the fix lands on `main`, reinstall the user's running app (`just install`) so the improvement is live immediately. Do not cut a GitHub release unless the user asks.

Dictionary additions the user requests (or that a triage clearly calls for) may be applied directly with the CLI; no code change or integration round needed.

## The user's steno always works (user decision, 2026-12-26)

The user must be able to use their installed steno reliably at any time, also while agents work on steno. Agents try the app only with a test copy, as described under "Run a test copy" in AGENTS.md. Say so in every steno implementation prompt. Before `just install`, check that no dictation or screen recording is in progress.
