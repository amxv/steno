# steno

steno is a macOS menu bar app for dictation and for showing coding agents what's on your screen.

- **Say it.** Tap fn, speak, tap again, and polished text is pasted into the field you're typing in. It spells names the way they appear on your screen and follows your own cleanup rules.
- **Show it.** Press fn-Shift to record your screen while you talk and click. When you stop, your coding agent gets a clean, timestamped transcript of what you said and clicked, with the clip behind it.

steno also has a command line, which agents use to look closer at a recording and to fix mistakes in a dictation.

## Install

On an Apple silicon Mac with macOS 26 or later:

```sh
curl -fsSL https://steno.ashray.xyz/install.sh | /bin/bash
```

Then follow the [quickstart](https://steno.ashray.xyz/docs/quickstart) to grant access and add your DeepInfra and Anthropic keys. steno updates itself daily; see the [changelog](https://steno.ashray.xyz/changelog).

## Screen recording for agents

Click into your agent's chat, press fn-Shift and show what you mean. Tap fn to stop, and steno pastes text like this:

```text
Screen recording, 0:14
/Users/you/Movies/steno/2026-12-26-101500
Look closer with `steno clips show 2026-12-26-101500`, see `steno help clips`.

0:01  When I click Sync, the whole list flashes.
0:04  [clicked "Sync" button in Fieldnotes]
0:04  [something flickered]
0:07  And this should say Saved, not Updated.
0:08  [clicked "Updated" in Fieldnotes]
0:10  The mockup has it right.
0:12  [clicked somewhere in Preview, window "mockup.png"]
```

- **Your words** come from the microphone and are cleaned up like a dictation. You can switch the microphone off and on as you record.
- **Clicks** name the button, link, tab or field, and the app it is in. When an app gives no name, you still get the app.
- **The clip** has the picture and the system audio, which stay on your Mac. System audio isn't transcribed here. To get other apps' sound as text, turn on **Include system audio** and dictate.
- **Your agent can look closer** with `steno clips`: the full timeline, any moment as a picture, or a check that nothing flickered.

This needs the Screen Recording permission. The recorder inside is [kinescope](https://github.com/amxv/kinescope), an open source screen recorder for coding agents. See [Show something to a coding agent](https://steno.ashray.xyz/docs/using-steno#show-something-to-a-coding-agent).

## Documentation

- [Using steno](https://steno.ashray.xyz/docs/using-steno), [Cleanup](https://steno.ashray.xyz/docs/cleanup), [Dictionary](https://steno.ashray.xyz/docs/dictionary) and [Models and providers](https://steno.ashray.xyz/docs/models)
- [Agents and the command line](https://steno.ashray.xyz/docs/agents): run `steno help` to start
- [Privacy and storage](https://steno.ashray.xyz/docs/privacy) and [Troubleshooting](https://steno.ashray.xyz/docs/troubleshooting)
- Reference: [command line](https://steno.ashray.xyz/docs/command-line), [how cleanup works](https://steno.ashray.xyz/docs/cleanup-internals), [files and captures](https://steno.ashray.xyz/docs/files), [install and updates](https://steno.ashray.xyz/docs/install-and-updates)

## Development

```sh
just setup-signing && just build && swift test
just install   # install the build to ~/Applications and relaunch
```

[Development](https://steno.ashray.xyz/docs/development) covers releases and the live cleanup corpus. Agents working on this repository start with [`AGENTS.md`](AGENTS.md).

## License

Apache License, Version 2.0. See [LICENSE](LICENSE).
