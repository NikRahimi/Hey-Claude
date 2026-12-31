# Hey Claude

Say "Hey Claude" to your Mac and talk to Claude, hands-free. It hears you, answers
out loud, and can do a few things on your Mac.

This is a personal project, not an official Anthropic app. It runs next to Siri and
doesn't replace it inside macOS.

## Set up

You need a Mac with macOS 14 or later, and Python 3.11 to 3.13
([python.org](https://www.python.org/downloads/macos/)).

1. Copy this folder to your Mac and open Terminal in it.
2. Run setup:

   ```sh
   chmod +x *.command && ./setup.command
   ```

3. Sign in to the Claude API. Either one works:
   - `ant auth login`, a browser sign-in with no key to manage. Get the
     [ant CLI](https://platform.claude.com/docs/en/cli-sdks-libraries/cli/quickstart) first.
   - Paste an API key from [platform.claude.com](https://platform.claude.com) when
     setup asks. It goes into your Keychain.
4. Start it:

   ```sh
   "./Hey Claude.command"
   ```

5. Allow the microphone when macOS asks. The first time Claude controls Music, Spotify
   or Reminders, macOS asks about that too.

**Start at login:** System Settings > General > Login Items > **+**, then choose
`Hey Claude.command`. A Terminal window stays open while it runs.

**Stop Siri answering too:** turn off Siri, or its voice trigger, in System Settings.

## What to say

- "Hey Claude, what's the weather in Boston?"
- "Hey Claude, set a pasta timer for nine minutes"
- "Hey Claude, open Safari"
- "Hey Claude, volume to thirty"
- "Hey Claude, play Pink + White by Frank Ocean on Spotify"
- "Hey Claude, pause the music"
- "Hey Claude, remind me to call the dentist" (added to Reminders, without an alert)
- "Hey Claude, run my Good Night shortcut"

You can also say just "Hey Claude", wait for the sound, then talk. After an answer
you have 6 seconds to follow up without repeating the name.

**Spotify:** Claude can play songs, albums, artists and public playlists. You need the
[Spotify desktop app](https://www.spotify.com/download/mac/), signed in. No Spotify
developer key is needed. A free account may shuffle or play something else, and Claude
can't see your Liked Songs or private playlists. Finding a song takes one web search.

**HomeKit and anything else:** make a Shortcut for it in the Shortcuts app. Claude can
run any Shortcut you have by name.

## Privacy and cost

- Speech is turned into text on your Mac. Audio is never uploaded or saved.
- Only what you say after "Hey Claude", and follow-ups, goes to the Claude API as text.
  During the follow-up window that includes anyone else talking nearby. Set
  `HEY_CLAUDE_FOLLOW_UP=0` to turn the window off.
- API use is billed to your Claude Console account, separately from normal use of the
  Claude app. Web searches cost extra. Set a spend limit in the Console.
- Claude Opus 5.6 needs 30-day data retention on the API.
- Claude can only use the tools in `hey_claude/mac_tools.py`. It has no shell or file
  access, but it can run your Shortcuts, so mind what those do.

## Settings

Set these as environment variables, for example in `~/.zshrc`.

| Variable | Default | What it does |
|---|---|---|
| `HEY_CLAUDE_MODEL` | `claude-opus-5-6` | Claude model. `claude-haiku-5-5` is much cheaper. |
| `HEY_CLAUDE_EFFORT` | `low` | `medium` or `high` thinks longer |
| `HEY_CLAUDE_VOICE` | system voice | A name from `say -v '?'` |
| `HEY_CLAUDE_WHISPER` | `base.en` | `tiny.en` is faster, `small.en` more accurate |
| `HEY_CLAUDE_FOLLOW_UP` | `6` | Follow-up window in seconds; `0` is off |
| `HEY_CLAUDE_FORGET_AFTER` | `600` | Seconds of quiet before a new conversation |

For a nicer voice, download a Premium one in System Settings > Accessibility >
Spoken Content > System Voice > Manage Voices.

## Troubleshooting

- **It doesn't wake up.** Run `"./Hey Claude.command" --listen-test`. It prints what it
  hears without contacting Claude. If "Claude" keeps coming out as another word, add
  that word to `_NAME` in `hey_claude/wake.py`.
- **It hears nothing.** Allow Terminal in System Settings > Privacy & Security >
  Microphone, then reopen Terminal.
- **It wakes up by mistake.** Remove words such as `cloud` from `_NAME`.
- **Test without a microphone:** `"./Hey Claude.command" --text`

## Limits

- English only.
- You can't interrupt it while it's talking; it ignores the microphone then.
- Timers are lost if you quit it, and it can't listen while the Mac is asleep.

## Tests

```sh
.venv/bin/python -m pip install pytest && .venv/bin/python -m pytest
```
