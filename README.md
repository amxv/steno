# steno

steno is a native macOS menu bar app for dictation. Tap fn, speak, then tap again to paste the transcript into the focused field. The result stays on the clipboard.

On Apple silicon with macOS 26+, Xcode 26 and `just`, run these commands from the checkout.

```sh
just setup-signing
just install
```

Grant Microphone and Accessibility in **Permissions…**, then add your provider key in **Settings → Models → Providers → Edit…**.

[Installation and first dictation](https://steno.ashray.xyz/docs/quickstart) · [Documentation](https://steno.ashray.xyz/docs)
