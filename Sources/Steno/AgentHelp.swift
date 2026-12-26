import StenoCore

/// The command line's help: `steno help` for the overview, `steno help <topic>` or
/// `steno <command> --help` for one command, `steno help triage` for the fix loop.
/// Written for an agent meeting steno for the first time.
nonisolated enum AgentHelp {
    static let overview = """
    steno: dictation for macOS. These commands run without the app window, so agents and scripts can use them.

    Usage:  steno <command> [arguments] [--json]
            steno help <command>    options and examples for one command
            steno help triage       find and fix a wrong transcript, step by step

    Look at dictations
      captures list           recent dictations, newest first (developer capture must be on)
      captures show [<id>]    every stage of one dictation: raw, dictionary, cleaned, delivered
      captures rerun [<id>]   clean a dictation again with today's prompt, dictionary and model
      screen-context          what steno reads from a window to help cleanup

    Try and fix cleanup
      cleanup                 clean text from stdin, to try a model, rule or screen terms
      instructions            the user's own cleanup rules: show, set, append, remove, clear
      dictionary              spellings and their sound-alikes: list, add, remove
      models                  transcription and cleanup model IDs

    Look at screen recordings
      clips                   what happened in a clip the user recorded: text, show, sheet, frame, assert, list

    Record audio
      record                  record an M4A with the running app and print its path

    Account and setup
      credits                 Claude API balance: show, connect, disconnect
      --check                 permissions, signature, hotkey and saved keys
      --version               the installed version

    Work on steno itself
      press                   work a test copy of steno, which has no shortcuts of its own

    Add --json for machine-readable output where a command offers it. Data lives in
    ~/Library/Application Support/steno; set STENO_DATA_DIR to read and write another folder.
    The running app picks up dictionary and instruction edits before the next dictation.
    """

    static let topics: [String: String] = [
        "triage": """
        Fix a wrong transcript

        1. Find it. Developer capture keeps the 10 newest dictations, up to 12 hours old, with every stage:
             defaults read com.amxv.steno DeveloperSaveDictationAudio   # prints 1 when on
             steno captures list
             steno captures show <id>
           If capture is off, ask the user before turning it on:
             defaults write com.amxv.steno DeveloperSaveDictationAudio -bool true   (then quit and reopen steno)

        2. Find the stage that got it wrong, by comparing the fields of `captures show`:
             rawTranscript wrong      the speech model misheard; a name or term goes in the dictionary
             dictionaryCorrected      a sound-alike replaced the wrong word; narrow or remove it
             cleaned wrong            cleanup changed meaning, grammar, spelling or formatting
             cleanupOutcome           anything but `completed` means the raw text was pasted

        3. Fix it at that stage, smallest fix first:
             steno dictionary add "Quorvex" --sounds-like "core vex"
             steno instructions append "Keep every request to the agent as a request."
           Try a rule before saving it, including on a sentence where it must not apply:
             echo "raw text" | steno cleanup --app goldengoose --style markdown --instructions "<saved rules plus the new one>"

        4. Check it: `steno captures rerun <id>` cleans the capture again and shows the old and new result.

        A habit of this one user belongs in `instructions` or `dictionary`. A mistake every user would
        hit belongs in steno's prompt (Sources/StenoCore/CleanupPrompt.swift); see AGENTS.md in the repo.
        """,
        "captures": """
        steno captures list [--limit <n>] [--json]
        steno captures show [latest|<id>] [--json]
        steno captures rerun [latest|<id>] [--model <id>] [--json]

        Dictations saved by developer capture, newest first: the 10 newest, up to 12 hours old. Turn capture on with
        `defaults write com.amxv.steno DeveloperSaveDictationAudio -bool true` and reopen steno.

          list     id, time, app, length, cleanup and delivery outcome and the start of the text
          show     every stage (raw, dictionary-corrected, cleaned, delivered), the models that ran,
                   timings, custom instructions, screen terms and the audio paths. An id prefix or a
                   file stem works; no id means the latest.
          rerun    cleans the capture's raw transcript again with today's dictionary, prompt, saved
                   model and instructions, and prints it beside the stored result. --model tries
                   another cleanup model (IDs from `steno models`). Billable.

        Examples:
          steno captures list --limit 5
          steno captures show 3CF7 --json
          steno captures rerun latest --model claude-opus-5-5-fast
        """,
        "cleanup": """
        steno cleanup [--style plain|terminal|markdown] [--app <name>] [--model <id>]
                      [--instructions <text>] [--screen-terms <list>] [--json] < transcript.txt

        Cleans text from stdin the way a dictation would be cleaned now: dictionary, prompt, saved
        model and saved instructions. Billable. Use it to try a fix before saving it.

          --style           formatting for the destination: plain (default), terminal or markdown
          --app             the destination app name the model is told about (default Notes)
          --model           another cleanup model for this run (IDs from `steno models`)
          --instructions    custom instructions for this run in place of the saved ones
          --screen-terms    comma-separated names as if read from the screen (no screenshot)

        Needs the provider's key in the Keychain, or in STENO_PROVIDER_KEY.

        Examples:
          echo "send an agent for this" | steno cleanup --app goldengoose --style markdown
          echo "ask brindle otter" | steno cleanup --screen-terms "Brindle Otter, check:all"
        """,
        "instructions": """
        steno instructions [show] [--json]
        steno instructions append [<rule>] [--json]
        steno instructions remove [<rule or passage>] [--json]
        steno instructions set [<rules>] [--json]
        steno instructions clear

        The user's own cleanup rules, one per line, sent with every dictation after steno's rules;
        where they conflict, the user's rule wins. The same text as Settings > Cleanup > Custom
        instructions. Edits take a lock shared with the app, and the running app uses them from the
        next dictation. Text can also come on stdin. The first 2,000 characters are sent.

          append   adds a rule on its own line; an identical rule is not added twice
          remove   removes a whole rule, or one passage that appears exactly once
          set      replaces every rule; clear removes them all

        Try a rule with `steno cleanup --instructions` before saving it.

        Examples:
          steno instructions
          steno instructions append "Write numbers as digits."
          steno instructions remove "Write numbers as digits."
        """,
        "dictionary": """
        steno dictionary list [--json]
        steno dictionary add <term> [--sounds-like <phrase>]... [--json]
        steno dictionary remove <term> [--sounds-like <phrase>]...

        Spellings the speech model gets wrong. A sound-alike is replaced with the term in every
        transcript before cleanup, and every term is sent to cleanup as vocabulary. Edits take a lock
        shared with the app, which reloads them within moments.

          add      creates the term, or merges sound-alikes into the entry spelled the same way
                   (any case) and adopts the new capitalization
          remove   removes one sound-alike with --sounds-like, or the whole entry without it

        Sound-alikes match whole words on every transcript, so avoid common words.

        Examples:
          steno dictionary add "Wispr Flow" --sounds-like "whisper flow"
          steno dictionary remove "Wispr Flow" --sounds-like "whisper flow"
        """,
        "clips": """
        steno clips list
        steno clips text [<clip>] [--json]
        steno clips show [<clip>] [--json]
        steno clips sheet [<clip>] <picture.png>
        steno clips frame [<clip>] --at <seconds> <picture.png>
        steno clips assert [<clip>] [--no-flicker] [--settles-within <seconds>]

        Screen recordings the user made with steno, usually to show you something. A clip is a folder
        in ~/Movies/steno. Give its name or path, or nothing for the latest. The 20 newest are kept.

          text     what the user said, cleaned up, and what they clicked, with times: the same text
                   that steno copies. If it is still being transcribed, the command waits up to a
                   minute. With --json also the flickers and `speechState`: done, none without a
                   microphone, failed or pending. Start here.
          show     one timeline of all that and of when and where the screen changed, what flickered,
                   and the stills
          sheet    all stills on one picture, with their times: the cheapest look at a whole clip
          frame    one moment as a full-size picture; times are seconds in the clip
          assert   exit status 0 if true, 3 if false, 4 if it can't tell

        In the folder: video.mp4 (its audio tracks are system audio and the microphone, in the order
        of `audio` in timeline.json), stills/, timeline.json and notes.json with speech and clicks.
        `started_at` in timeline.json is Unix time, to line the clip up with logs. `microphone_off` has
        the times when the user had switched the microphone off. The pointer is not in the picture. Most agents can't open video, so look at stills and frames.

        Examples:
          steno clips text
          steno clips show
          steno clips frame --at 7.4 /tmp/flicker.png
          steno clips sheet 2026-12-23-143900 /tmp/overview.png
        """,
        "record": """
        steno record --seconds <n> [--json]
        steno record start [--json]
        steno record status [<id>] [--json]
        steno record stop [<id>] [--json]
        steno record cancel [<id>] [--json]

        Records with the running steno app, which must be open, and saves an M4A in ~/Music/steno.
        It uses steno's microphone permission and audio settings, shows the recording indicator, and
        mixes in audio from other apps when Settings > General > Include system audio is on. Nothing
        is transcribed, and the clipboard is left alone. A recording keeps its pauses and stops at
        20 minutes. The folder keeps the 10 newest recordings; copy a file elsewhere to keep it longer.

          --seconds   records for n seconds (1 to 1199), then prints the saved file's path
          start       starts an open-ended recording and prints its id
          status      whether a recording is running and for how long; with an id, also the
                      outcome of the last command recording
          stop        stops the recording, saves it and prints its path
          cancel      discards the recording

        Only one recording runs at a time. steno refuses to start while the user is dictating or
        recording, or has a recording waiting for Retry. A recording you started this way keeps
        running if the command is interrupted; stop or cancel it. The user can stop it too, with
        the audio shortcut or Esc. Exits 1 when the recording fails or is cancelled by the user.

        Examples:
          steno record --seconds 30
          steno record start --json
          steno record stop --json   # {"audioPath": "...", "durationSeconds": 41.2, "state": "saved", ...}
        """,
        "press": """
        steno press <key> [--json]

        Works a running test copy, and prints its state after the key. Build one with `just test-app`
        in steno's repository, and use the binary in it for this command, not `steno`. The installed
        app refuses.

        Keys: \(RecordingCommand.Key.allCases.map(\.rawValue).joined(separator: ", "))

          dictation, audio, screen   what the shortcuts do
          cancel                     Esc
          microphone                 switches the microphone of a screen recording
          download, discard          the other buttons of a screen recording
          recover, retry             the items in the menu
          state                      nothing, only prints the state
        """,
        "models": """
        steno models [--json]

        The transcription models, and the cleanup model IDs that `--model` accepts, with the saved
        choice of each.
        """,
        "screen-context": """
        steno screen-context [--app <name>] [--image <path>] [--json]

        What a dictation started in that app would send cleanup as screen context: the names and
        terms read from its focused window, and the screenshot's size. --image saves the screenshot.
        Nothing is uploaded. Without --app it reads the frontmost app. A screenshot needs Screen
        Recording for the process running the command.

        Example:
          steno screen-context --app Dia --image /tmp/dia.jpg
        """,
        "credits": """
        steno credits [--json]
        steno credits connect [--json] < session.txt
        steno credits disconnect

        The Claude API balance of every API organization the saved platform.claude.com session can
        read, with grants, expiry dates and month-to-date spend. `connect` reads a sessionKey cookie,
        or a Cookie header holding it, from stdin, checks it and saves it in the Keychain.
        STENO_CONSOLE_SESSION supplies a session without the Keychain. The session is never printed.
        """
    ]

    /// Help for `topic`, or nil when there is none.
    static func text(for topic: String) -> String? {
        topics[topic == "capture" ? "captures" : topic]
    }
}
