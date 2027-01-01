#!/bin/zsh
# Checks the parts that only work on a Mac. Run setup.command first.
set -e
beep="${0:A:h}/beep.mp3"
cd "$(dirname "$0")/.."
home="$HOME/Library/Application Support/Hey Claude"
python="$home/venv/bin/python"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

echo "== Scripts for other apps compile"
"$python" - "$work" <<'PY'
import subprocess, sys
from hey_claude import mac_tools as m
scripts = {"volume": m._VOLUME, "reminder": m._REMINDER, "music": m._MEDIA["Music", "next"]}
for name, script in scripts.items():
    subprocess.run(["osacompile", "-o", f"{sys.argv[1]}/{name}.scpt", "-e", script], check=True)
    print("ok", name)
tools = m.MacTools(print, lambda q: {})
print(tools.run("set_volume", {"percent": 30}))
print(tools.run("list_shortcuts", {})[:80])
PY

echo "== Key goes into the Keychain and back"
fake="sk-ant-test-0000000000000000000000"
if security find-generic-password -s hey-claude >/dev/null 2>&1; then
  echo "skipped: a key is already saved"
else
  echo "add-generic-password -U -a hey-claude -s hey-claude -w $fake" | security -i
  "$python" -c "from hey_claude.config import keychain_key; assert keychain_key() == '$fake'; print('ok')"
  security delete-generic-password -s hey-claude >/dev/null
fi

echo "== ElevenLabs speech plays, and the Mac voice takes over"
PYTHONPATH="$PYTHONPATH:$PWD/tests" "$python" - "$beep" <<'PY'
import sys, threading, time
from pathlib import Path
import fake_elevenlabs
from hey_claude import config, elevenlabs, speech
server = fake_elevenlabs.make()
server.answer = (200, Path(sys.argv[1]).read_bytes())
threading.Thread(target=server.serve_forever, daemon=True).start()
elevenlabs.URL = f"http://127.0.0.1:{server.server_port}"
config.current = lambda: config.Settings(speaker="elevenlabs", eleven_voice="voice0001")
config.keychain_key = lambda service: fake_elevenlabs.KEY
used, play = [], speech.Speaker._play
def watch(self, command, text=""):
    start = time.monotonic(); worked = play(self, command, text)
    used.append((command[0], worked)); print(command[0], worked, round(time.monotonic() - start, 1), "s")
    return worked
speech.Speaker._play = watch
speaker = speech.Speaker()
speaker.say("One."); speaker.say("Two."); speaker.wait()
server.answer = (401, b"quota_exceeded")
speaker.say("Three."); speaker.wait()
assert used == [("afplay", True)] * 2 + [("say", True)], used
print("ok")
PY

echo "== The built-in voice speaks clearly, and quickly"
"$python" - <<'PY'
import subprocess, time, wave
import numpy as np
from hey_claude import builtin_voice, config, speech
from hey_claude.transcribe import Transcriber
hear = Transcriber()  # loaded first, as in the app
start = time.monotonic(); voice = builtin_voice.BuiltInVoice(); voice.prepare()
print("voice loaded in", round(time.monotonic() - start, 1), "s")
wrong = 0
for name in builtin_voice.VOICES:
    config.current = lambda: config.Settings(builtin_voice=name)
    for text, words in (("Sure! Playing Billie Eilish now.", ("billi", "now")),
                        ("It's 38 degrees in Boston, and it costs $4.50.", ("38", "boston", "50"))):
        start = time.monotonic(); path = voice.fetch(text); took = time.monotonic() - start
        with wave.open(str(path)) as file:
            sound = np.frombuffer(file.readframes(file.getnframes()), np.int16) / 32768
        long = len(sound) / 24000
        n = len(sound) * 2 // 3
        heard = hear(np.interp(np.arange(n) * 1.5, np.arange(len(sound)), sound).astype(np.float32))
        good = all(word in heard.lower().replace("y", "i") or word in heard.lower() for word in words)
        wrong += not good; path.unlink()
        print("ok " if good else "BAD", name, f"{took:.1f} s for {long:.1f} s of speech, volume {np.sqrt(np.mean(sound**2)):.2f}:", heard)
config.current = lambda: config.Settings()
used, play = [], speech.Speaker._play
def watch(self, command, text=""):
    worked = play(self, command, text); used.append((command[0], worked)); return worked
speech.Speaker._play = watch
speaker = speech.Speaker(); speaker.say("One. "); speaker.say("Two."); speaker.wait()
print(used)
assert used == [("afplay", True)] * 2 and not wrong
print("ok")
PY

echo "== The app's background process starts, and stops when the app goes away"
SECONDS=0
sleep 12 | ANTHROPIC_API_KEY=unused "$python" -m hey_claude --app >"$work/events" 2>"$work/errors" || true
cat "$work/events"; tail -3 "$work/errors"
grep -q '"status", "text": "listening"' "$work/events"
(( SECONDS < 20 )) && echo ok

echo "== Updating"
update="$HOME/Applications/Hey Claude.app/Contents/Resources/update.sh"
git clone -q . "$work/remote"
git -C "$work/remote" checkout -q -B release
export HEY_CLAUDE_REPO="file://$work/remote"
[[ "$(zsh "$update" check)" == current ]] && echo "ok nothing new"
echo "# test" >> "$work/remote/hey_claude/wake.py"
git -C "$work/remote" -c user.name=t -c user.email=t@localhost commit -qam "A shiny new thing"
[[ "$(zsh "$update" check)" == $'available\nA shiny new thing' ]] && echo "ok found it"
zsh "$update" install
[[ "$(tail -1 "$home/hey_claude/wake.py")" == "# test" ]]
[[ "$(zsh "$update" check)" == current ]] && echo "ok installed"
sleep 2; pgrep -x HeyClaude >/dev/null && echo "ok reopened"
unset HEY_CLAUDE_REPO
echo "from GitHub, no key: $(zsh "$update" check | head -1)"
[[ "$(zsh "$update" key)" == ssh-ed25519* ]] && echo "ok made a key"
rm "$home/updates/key" "$home/updates/key.pub"

echo "== Spoken wake phrases"
say_to() { say -o "$work/$1.wav" --data-format=LEI16@16000 "$2"; }
say_to hey1 "Hey Claude, what's the weather in Boston?"
say_to name1 "Claude, open Safari"
say_to name2 "Claude, set a timer for nine minutes"
say_to none1 "I put the files in the cloud yesterday"
say_to none2 "Hey Siri, what time is it?"
"$python" - "$work" <<'PY'
import sys, wave
from pathlib import Path
import numpy as np
from hey_claude.audio import FRAME, Segmenter
from hey_claude.transcribe import Transcriber
from hey_claude.wake import extract_command
hear, wrong = Transcriber(), 0
for path in sorted(Path(sys.argv[1]).glob("*.wav")):
    with wave.open(str(path)) as file:
        sound = np.frombuffer(file.readframes(file.getnframes()), np.int16) / 32768
    sound = np.concatenate([np.zeros(16000), sound * 0.5, np.zeros(24000)]).astype(np.float32)
    segmenter = Segmenter()
    said = [hear(u) for i in range(0, len(sound) - FRAME, FRAME)
            if (u := segmenter.push(sound[i:i + FRAME])) is not None]
    for wake in ("hey_claude", "claude"):
        woke = any(extract_command(s, wake) is not None for s in said)
        expected = path.stem.startswith("hey") or (path.stem.startswith("name") and wake == "claude")
        wrong += woke != expected
        print("ok " if woke == expected else "BAD", wake, said)
noise = np.random.default_rng(1)
for name, sound in (("hiss", noise.normal(0, 0.05, 48000)),
                    ("rumble", np.convolve(noise.normal(0, 0.5, 48000), np.ones(80) / 80, "same")),
                    ("silence", np.zeros(48000))):
    said = hear(sound.astype(np.float32))
    woke = extract_command(said, "claude") is not None
    wrong += woke
    print("BAD" if woke else "ok ", name, repr(said))
print("noise filter:", hear.filter_noise, "python", sys.version.split()[0])
sys.exit(wrong > 0)
PY
