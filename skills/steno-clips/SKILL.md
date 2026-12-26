---
name: steno-clips
description: Understand a screen recording the user made with steno. Use it when a message contains a path under Movies/steno, starts with "Screen recording," or refers to something the user recorded or showed on their Mac.
---

# steno clips

The user recorded their screen to show you something, and pasted the clip's path with what they said and clicked. The words tell you what they mean, the clip shows it. Look before you answer.

```bash
steno clips text CLIP                              # what the user said and clicked, waits if it is not ready
steno clips show CLIP                              # speech, clicks, changes, flickers and stills on one timeline
steno clips sheet CLIP /tmp/overview.png           # all stills on one picture
steno clips frame CLIP --at 7.4 /tmp/moment.png    # one moment, full size
steno clips assert CLIP --no-flicker               # exit status 0 if true, 3 if false, 4 if it can't tell
```

`CLIP` is the folder's name or path. Without it, commands use the latest clip.

1. Read the pasted text. If it says that the words are still being transcribed, get them with `text`. Then run `show`.
2. Look at the sheet for the whole story, and at frames for the moments the user talks about. People speak a little before or after what they mean, so also look a second to each side.
3. For something short, such as a flicker, take frames just before it, during it and just after it. `show` has its time, its length in milliseconds and its place in pixels.
4. Say what you saw in a sentence before you act on it, so that the user can correct you.

- Don't try to open `video.mp4` unless you can watch video.
- When the user moves to another display, the video goes on with that one. `show` says when.
- The user can switch the microphone off for parts of a recording. `show` says for how long, and `microphone_off` in `timeline.json` says when. Silence there is on purpose, so don't ask what they said.
- The pointer is not in the picture. Clicks are listed by name instead. `somewhere in` an app means it gave no name for what was clicked, so look at a frame.
- What flickers in one place at even intervals is usually an animation, such as a caret or a spinner.
- `started_at` in `timeline.json` is Unix time. Add a moment's seconds to find it in logs.
- You can't start a recording. If the clip doesn't show enough, ask the user for another and say what to show.
- The screen can hold private things that have nothing to do with the task. Leave them out of your answers, and don't copy pictures elsewhere.
