---
title: Install and updates
description: What the installer does, daily updates, and moving an older install.
order: 12
category: Reference
---

## The installer

`curl -fsSL https://steno.ashray.xyz/install.sh | /bin/bash` downloads the latest stable release from GitHub, checks its SHA-256 digest and code signature, installs `/Applications/steno.app`, adds the `steno` command to `~/.local/bin`, registers the daily update job and opens steno. It needs an Apple silicon Mac with macOS 26 or later and an account that can write to `/Applications`; on a standard account it stops and says so. While the repository is private, it needs a signed-in GitHub CLI.

## Updates

A LaunchAgent for your account checks GitHub at noon each day, or when your Mac wakes if it was asleep, and installs a newer signed release. An update takes effect the next time steno opens, so a recording in progress finishes first.

```sh
/bin/bash /Applications/steno.app/Contents/Resources/install.sh --check            # is there an update?
/bin/bash /Applications/steno.app/Contents/Resources/install.sh --update           # install it now
/bin/bash /Applications/steno.app/Contents/Resources/install.sh --disable-updates  # remove the daily job
```

Running the website installer again turns updates back on. To check on another interval, pass it in seconds: `curl -fsSL https://steno.ashray.xyz/install.sh | STENO_UPDATE_INTERVAL=43200 /bin/bash` checks every 12 hours.

## Moving from ~/.local/bin

Earlier releases installed `~/.local/bin/steno.app`. The next daily update, or running the installer again, copies that install to `/Applications`, points the update job there and removes the old bundle. If steno is still open from the old place, a link stands in until a later update after you next log in, so nothing stops working. Settings, keys, the dictionary and history stay where they are, and macOS keeps the permissions because they follow steno's signature, not its folder. If the shortcut or paste stops working after the move, click **Relaunch steno** in **Settings → Permissions**.
