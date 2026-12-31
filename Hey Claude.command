#!/bin/zsh
# Starts the assistant. Double-click it, or add it to your Login Items.
cd "$(dirname "$0")"

if [[ ! -x .venv/bin/python ]]; then
  echo "Run setup.command first."
  exit 1
fi
if [[ -z "$ANTHROPIC_API_KEY" ]]; then
  key="$(security find-generic-password -s hey-claude -w 2>/dev/null)"
  [[ -n "$key" ]] && export ANTHROPIC_API_KEY="$key"
  unset key
fi
exec .venv/bin/python -m hey_claude "$@"
