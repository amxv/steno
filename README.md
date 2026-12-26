# steno

steno is a macOS menu bar app for dictation. Tap fn, speak, tap again, and polished text is pasted into the field you're typing in. It spells names the way they appear on your screen, follows your own cleanup rules, and has a command line that coding agents can use to fix its mistakes. It can also record your screen while you talk, and hand a coding agent the clip with what you said and clicked.

## Install

On an Apple silicon Mac with macOS 26 or later:

```sh
curl -fsSL https://steno.ashray.xyz/install.sh | /bin/bash
```

Then follow the [quickstart](https://steno.ashray.xyz/docs/quickstart) to grant access and add your DeepInfra and Anthropic keys. steno updates itself daily; see the [changelog](https://steno.ashray.xyz/changelog).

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
