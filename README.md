# Hey Claude

Say "Hey Claude" to your Mac and talk to Claude, hands-free. It hears you, answers
out loud, and can do a few things on your Mac.

This is a personal project, not an official Anthropic app. It runs next to Siri and
doesn't replace it inside macOS. The Claude name and logo belong to Anthropic, so keep this
for personal use.

## Set up

You need a Mac with macOS 14 or later. The Liquid Glass look needs macOS 26 or later;
earlier versions get frosted glass.

1. Install Python from [python.org](https://www.python.org/downloads/macos/) if you don't
   have Python 3.11 to 3.15. On 3.15, background noise is filtered a little less well for
   now, because one package isn't out for it yet.
2. Open Terminal in this folder and run setup. If it asks to install Apple's command line
   tools, let it, then run it again.

   ```sh
   chmod +x setup.command && ./setup.command
   ```

3. The app opens. On the **Claude** tab, choose how to connect:
   - **API key:** paste a key from [platform.claude.com](https://platform.claude.com). It goes
     into your Keychain. If you already use `ant auth login`, you don't need a key.
   - **Claude Code:** uses your own [Claude Code](https://code.claude.com/docs/en/setup) on
     this Mac, so there's no key. Install it, then type `claude` in Terminal and sign in.
     It needs a paid Claude plan or a Console account.
4. Allow the microphone when macOS asks. The first time Claude controls Music, Spotify or
   Reminders, macOS asks about that too.

The app is in the Applications folder inside your home folder, and lives in the menu bar.

**Updates:** the app checks twice a day and shows an **Update** button when there is a new
version, which runs the update in a Terminal window. Only versions that passed the Mac tests are offered (the `release` branch). Your
settings and key are kept. You can also download this again and run setup again.

**Stop Siri answering too:** turn off Siri, or its voice trigger, in System Settings.

## Settings

Open them from the menu bar icon.

- **General:** respond to "Hey Claude" or just "Claude", color, open at login, updates.
  **More options** holds the rest: follow-up time, sound, speech recognition, tone, model,
  quick or careful answers, web search, Shortcuts, and how frosted the glass is
- **Voice:** voice and speed
- **Claude:** API key or Claude Code, your name and what Claude should know about you
- **Activity:** what it heard, said and did since it was opened

## What to say

- "Hey Claude, what's the weather in Boston?"
- "Hey Claude, set a pasta timer for nine minutes"
- "Hey Claude, open Safari" or "quit Safari"
- "Hey Claude, open Bluetooth" (or Wi-Fi, Displays, Battery and other System Settings pages)
- "Hey Claude, open my Downloads"
- "Hey Claude, volume to thirty", "a bit louder" or "mute"
- "Hey Claude, turn on dark mode"
- "Hey Claude, how's my battery?"
- "Hey Claude, directions to the airport"
- "Hey Claude, turn off the screen"
- "Hey Claude, play Pink + White by Frank Ocean on Spotify"
- "Hey Claude, pause the music"
- "Hey Claude, remind me to call the dentist at three"
- "Hey Claude, run my Good Night shortcut"

A pill drops in at the top right when it hears its name, and moves with your voice. It stays
while your mouse is on it. The X on its corner closes
it and ends the conversation. **Show more** opens it up, to read the whole answer and type to
Claude. **Open in Claude** there carries on with that conversation in the Claude app, or in
Terminal if you don't have it. With an API key, it opens **Activity** instead.

You can also say just "Hey Claude", wait for the sound, then talk. After an answer
you have 6 seconds to follow up without repeating the name.

**Bluetooth, Wi-Fi and brightness:** Claude opens the right System Settings page, and you
flip the switch. It can't send messages, make calls or change files.

**Spotify:** Claude can play songs, albums, artists and public playlists. You need the
[Spotify desktop app](https://www.spotify.com/download/mac/), signed in. No Spotify
developer key is needed. A free account may shuffle or play something else, and Claude
can't see your Liked Songs or private playlists. Finding a song takes one web search.

**HomeKit and anything else:** make a Shortcut for it in the Shortcuts app. Claude can
run any Shortcut you have by name.

**A more human voice:** on the **Voice** tab, choose ElevenLabs, paste a key from
[elevenlabs.io](https://elevenlabs.io/app/settings/api-keys) and pick a voice. The key
needs access to Text to Speech, and read access to Voices. The suggested voices need a
paid ElevenLabs plan. **British accent** makes three versions of a suggested voice to
choose from, which uses credits and needs write access to Voices. These aren't the Claude app's
own voices, which other apps can't use.

## Privacy and cost

- Speech is turned into text on your Mac. Audio is never uploaded or saved.
- Only what you say after "Hey Claude", and follow-ups, goes to the Claude API as text.
  During the follow-up window that includes anyone else talking nearby. You can turn it off in
  settings.
- With "Claude" as the wake phrase, it is more likely to wake by accident and send what
  was said.
- API use is billed to your Claude Console account, separately from normal use of the
  Claude app. Web searches cost extra. Set a spend limit in the Console.
- With Claude Code, your requests go through the program Anthropic ships, unchanged, with the
  account you signed in to there, and count toward that account's limits. Hey Claude never
  sees the sign-in. It gives Claude Code web search and the tools below, and nothing else: no
  files and no commands. Claude Code keeps these conversations on your Mac, like any other,
  so that you can open them. Once opened, it's the normal Claude Code, which can
  work with files and run commands if you let it. With web search off, it can't look up particular music.
  Anthropic's [terms](https://code.claude.com/docs/en/legal-and-compliance) apply to your use.
- If you choose an ElevenLabs voice, the text of Claude's replies goes to ElevenLabs and
  uses your credits there. With a Mac voice it stays on your Mac.
- Claude Opus 5.6 needs 30-day data retention on the API.
- Claude can only use the tools in `hey_claude/mac_tools.py`. It has no shell or file
  access, but it can run your Shortcuts, so mind what those do.

## Troubleshooting

- **It doesn't wake up.** See what it hears, without contacting Claude. Pause the app first.

  ```sh
  cd ~/Library/Application\ Support/Hey\ Claude && venv/bin/python -m hey_claude --listen-test
  ```

  If "Claude" keeps coming out as another word, add that word in `hey_claude/wake.py` and
  run setup again.
- **It hears nothing.** Allow Hey Claude in System Settings > Privacy & Security >
  Microphone. After an update you may need to allow it again.
- **"Something went wrong".** The Activity tab has the reason. Details are in
  `~/Library/Application Support/Hey Claude/engine.log`.
- **Test by typing:** use the command above with `--text`.

## Limits

- English only.
- You can't interrupt it by voice while it's talking. Click the circle on the pill instead.
- Timers are lost if you quit it, and it can't listen while the Mac is asleep.

## Remove it

Quit it, then delete the app, `~/Library/Application Support/Hey Claude`, and the
`hey-claude` and `hey-claude-elevenlabs` items in Keychain Access.

## Tests

GitHub also builds and tests every push on a Mac (`.github/workflows/mac.yml`).

```sh
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt pytest
.venv/bin/pip install --no-deps faster-whisper==1.2.1
.venv/bin/python -m pytest
```
