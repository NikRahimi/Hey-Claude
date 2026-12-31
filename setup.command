#!/bin/zsh
# One-time setup. Double-click it, or run: ./setup.command
set -e
cd "$(dirname "$0")"

if [[ "$(uname)" != "Darwin" ]]; then
  echo "Hey Claude needs a Mac."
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

echo "Installing (this takes a minute or two)..."
$python -m venv .venv
.venv/bin/python -m pip install --quiet --upgrade pip
.venv/bin/python -m pip install --quiet -r requirements.txt

if [[ -z "$ANTHROPIC_API_KEY" ]] && ! security find-generic-password -s hey-claude >/dev/null 2>&1; then
  echo
  echo "Paste your Claude API key (from https://platform.claude.com), twice."
  echo "It is stored in your Mac's Keychain and won't show as you type."
  echo "If you already use 'ant auth login', press Ctrl+C here; setup is finished."
  security add-generic-password -a "$USER" -s hey-claude -w
fi

echo
echo 'Done. Double-click "Hey Claude.command" to start.'
