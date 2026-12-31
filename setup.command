#!/bin/zsh
# Installs Hey Claude, or updates it. Run: ./setup.command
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

python=""
for candidate in python3.13 python3.12 python3.11 python3; do
  if command -v $candidate >/dev/null &&
     $candidate -c 'import sys; sys.exit(not (3, 11) <= sys.version_info[:2] <= (3, 13))' 2>/dev/null; then
    python=$candidate
    break
  fi
done
if [[ -z "$python" ]]; then
  echo "Python 3.11 to 3.13 is needed. Install 3.13 from https://www.python.org/downloads/macos/"
  echo "then run this again."
  exit 1
fi

home="$HOME/Library/Application Support/Hey Claude"
echo "Installing the assistant (a minute or two)..."
mkdir -p "$home"
$python -m venv --clear "$home/venv"
"$home/venv/bin/python" -m pip install --quiet --disable-pip-version-check -r requirements.txt
rm -rf "$home/hey_claude"
cp -R hey_claude "$home/hey_claude"

echo "Building the app..."
osascript -e 'if application id "local.hey-claude" is running then tell application id "local.hey-claude" to quit' >/dev/null 2>&1 || true
zsh app/build.sh "$HOME/Applications"

echo
echo "Done. Hey Claude is in the Applications folder inside your home folder."
echo "You can delete this download."
open "$HOME/Applications/Hey Claude.app"
