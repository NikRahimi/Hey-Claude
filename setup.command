#!/bin/zsh
# Installs Hey Claude, or updates it. Run: ./setup.command
# Everything is prepared first, so a failed update leaves the working version alone.
set -e
cd "$(dirname "$0")"

if [[ "$(uname)" != "Darwin" ]]; then
  echo "Hey Claude needs a Mac."
  exit 1
fi

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple's free command line tools are needed to build the app."
  echo "Click Install in the window that opens. When it finishes, run this again."
  xcode-select --install || true
  exit 1
fi

home="$HOME/Library/Application Support/Hey Claude"
app="$HOME/Applications/Hey Claude.app"
stage="$home/staged"
rm -rf "$home/staged"
mkdir -p "$stage" "$HOME/Applications"

# The Python packages, unless they are the same as before.
if ! cmp -s requirements.txt "$home/requirements.txt" ||
   ! "$home/venv/bin/python" -c "import anthropic, faster_whisper, sounddevice, sherpa_onnx" 2>/dev/null; then
  # Python may be outside the short PATH that apps get.
  frameworks=/Library/Frameworks/Python.framework/Versions
  export PATH="$PATH:/usr/local/bin:/opt/homebrew/bin"
  for number in 3.13 3.14 3.12 3.11 3.15; do export PATH="$PATH:$frameworks/$number/bin"; done
  python=""
  # 3.15 comes after the others because the better noise filter isn't out for it yet.
  for candidate in $HEY_CLAUDE_PYTHON python3.13 python3.14 python3.12 python3.11 python3.15 python3; do
    if command -v $candidate >/dev/null &&
       $candidate -c 'import sys; sys.exit(not (3, 11) <= sys.version_info[:2] <= (3, 15))' 2>/dev/null; then
      python=$candidate
      break
    fi
  done
  if [[ -z "$python" ]]; then
    echo "Python 3.11 to 3.15 is needed. Install it from https://www.python.org/downloads/macos/"
    echo "then run this again."
    exit 1
  fi
  echo "Installing the assistant (a minute or two)..."
  $python -m venv "$stage/venv"
  "$stage/venv/bin/python" -m pip install --quiet --disable-pip-version-check -r requirements.txt
  "$stage/venv/bin/python" -m pip install --quiet --disable-pip-version-check --no-deps "faster-whisper==1.2.1"
fi

# The app, unless it is the same as before. Keeping it also keeps its permissions.
fingerprint="$(cat app/*(.) app/voices/* | shasum | cut -d' ' -f1)"
if [[ ! -d "$app" || "$fingerprint" != "$(cat "$home/app-fingerprint" 2>/dev/null)" ]]; then
  echo "Building the app..."
  zsh app/build.sh "$stage"
fi
cp -R hey_claude "$stage/hey_claude"

# Claude's built-in voice, once. If it fails, the assistant tries again later.
if [[ ! -d "$home/voice" ]]; then echo "Downloading Claude's voice (130 MB)..."; fi
python="$home/venv/bin/python"
if [[ -d "$stage/venv" ]]; then python="$stage/venv/bin/python"; fi
PYTHONPATH="$stage" "$python" -m hey_claude.builtin_voice 2>/dev/null ||
  echo "That didn't work. Hey Claude will use the Mac's voice and try again later."

version="$(cat version.txt)"
if [[ "$version" == *Format* ]]; then  # a git checkout, not a download
  version="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
fi

# Everything is ready: swap it in.
pkill -x HeyClaude || true
sleep 1
if [[ -d "$stage/venv" ]]; then
  rm -rf "$home/venv"
  mv "$stage/venv" "$home/venv"
  cp requirements.txt "$home/requirements.txt"
fi
rm -rf "$home/hey_claude"
mv "$stage/hey_claude" "$home/hey_claude"
if [[ -d "$stage/Hey Claude.app" ]]; then
  rm -rf "$app"
  mv "$stage/Hey Claude.app" "$app"
  echo "$fingerprint" > "$home/app-fingerprint"
fi
echo "$version" > "$home/version"

echo
echo "Done. Hey Claude is in the Applications folder inside your home folder."
echo "You can delete this download."
open "$app"
