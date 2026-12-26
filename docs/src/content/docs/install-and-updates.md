---
title: Install and updates
description: What the installer does, daily updates, and the move to ~/Applications.
order: 12
category: Reference
---

## The installer

`curl -fsSL https://steno.ashray.xyz/install.sh | /bin/bash` downloads the latest stable release from GitHub, checks its SHA-256 digest and code signature, installs `~/Applications/steno.app`, adds the `steno` command to `~/.local/bin`, registers the daily update job and opens steno. It needs an Apple silicon Mac with macOS 26 or later. steno is installed for your account only, so it doesn't need an administrator. While the repository is private, it needs a signed-in GitHub CLI.

## Updates

A LaunchAgent for your account checks GitHub at noon each day, or when your Mac wakes if it was asleep, and installs a newer signed release. If steno is open, it keeps working and restarts into the new version by itself, a few seconds after nothing is going on. It waits for a dictation, an audio message or a screen recording to finish, for its menu and windows to close, and while a cancelled dictation can still be recovered or a failed one retried. The restart doesn't take focus, and a dictation you start at that very moment goes ahead.

Versions up to 0.6.1 don't restart by themselves. When they update to a later version, they keep working as they are until you reopen steno.

```sh
/bin/bash ~/Applications/steno.app/Contents/Resources/install.sh --check            # is there an update?
/bin/bash ~/Applications/steno.app/Contents/Resources/install.sh --update           # install it now
/bin/bash ~/Applications/steno.app/Contents/Resources/install.sh --disable-updates  # remove the daily job
```

Running the website installer again turns updates back on. To check on another interval, pass it in seconds: `curl -fsSL https://steno.ashray.xyz/install.sh | STENO_UPDATE_INTERVAL=43200 /bin/bash` checks every 12 hours.

## Moving from /Applications

Up to 0.6.0, steno was installed in `/Applications`, and before 0.3 in `~/.local/bin`. Such an install moves to `~/Applications` by itself: the first time steno opens after the update, or with the next daily update if that comes first. You can also run the installer again. The update job, the `steno` command and launch at login follow, and stay off if you turned them off. Settings, keys, the dictionary and history aren't touched. macOS keeps the permissions, because they follow steno's signature and not its folder.

A steno that is open keeps running, and nothing you are recording is interrupted. While it runs from the old place, or until the update job is loaded from the new one, a link to `~/Applications/steno.app` stands in there. steno removes it the next time it opens, or with a daily update after you next log in. A move that was cut short is finished the same way.

Two things can stop it, and steno tells you:

- Your account can't remove the copy in `/Applications`. steno runs from `~/Applications` and leaves the old copy for you to delete in Finder. Opening the old one opens the new one.
- Something else is at `~/Applications/steno.app`. steno stays where it is and doesn't update until you move or rename that.

On a Mac with several accounts that shared `/Applications/steno.app`, run the installer once in each account.

If the shortcut or paste stops working after the move, click **Relaunch steno** in **Settings → Permissions**.
