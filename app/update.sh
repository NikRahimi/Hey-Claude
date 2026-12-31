#!/bin/zsh
# Checks for and installs new versions. The app runs this.
#   update.sh check    prints current, available (then what's new), access or failed
#   update.sh key      prints the public half of this Mac's read-only GitHub key
#   update.sh install  installs the version that check found
set -u
home="$HOME/Library/Application Support/Hey Claude"
folder="$home/updates"
source="$folder/source"
key="$folder/key"
repo="${HEY_CLAUDE_REPO:-https://github.com/NikRahimi/Hey-Claude.git}"
private_repo="git@github.com:NikRahimi/Hey-Claude.git"
# Only versions that passed the Mac tests reach this branch.
branch="+refs/heads/release:refs/remotes/app/release"
mkdir -p "$folder"
chmod 700 "$folder"
export GIT_TERMINAL_PROMPT=0

fetch() {
  [[ -d "$source/.git" ]] || git init -q "$source" || return 1
  # Works without a key if the repo is public.
  git -C "$source" -c credential.helper= fetch -q "$repo" "$branch" && return 0
  [[ -f "$key" ]] || return 1
  # GitHub's published host key, so nobody can stand in for GitHub.
  print -r -- "github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl" > "$folder/known_hosts"
  GIT_SSH_COMMAND="ssh -i '$key' -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=15 \
    -o StrictHostKeyChecking=yes -o 'UserKnownHostsFile=\"$folder/known_hosts\"'" \
    git -C "$source" fetch -q "$private_repo" "$branch"
}

case "${1:-}" in
check)
  if ! problem="$(fetch 2>&1)"; then
    case "$problem" in
      *"Could not resolve"* | *"Couldn't connect"* | *"Failed to connect"* | *"timed out"*)
        print "failed"; print "No internet connection." ;;
      *"Permission denied"* | *"not found"* | *"could not read Username"* | *"Authentication failed"*)
        print "access" ;;
      *) print "failed"; print -r -- "${problem##*$'\n'}" ;;
    esac
    exit 0
  fi
  installed="$(cat "$home/version" 2>/dev/null)"
  newest="$(git -C "$source" rev-parse refs/remotes/app/release)"
  if [[ "$installed" == "$newest" ]] ||
     git -C "$source" merge-base --is-ancestor "$newest" "$installed" 2>/dev/null; then
    print "current"
  else
    print "available"
    git -C "$source" log -8 --format=%s "$installed..$newest" 2>/dev/null ||
      git -C "$source" log -1 --format=%s "$newest"
  fi
  ;;
key)
  [[ -f "$key" ]] || ssh-keygen -q -t ed25519 -N "" -C "Hey Claude updates" -f "$key" || exit 1
  cat "$key.pub"
  ;;
install)
  git -C "$source" checkout -q --force --detach refs/remotes/app/release || exit 1
  exec zsh "$source/setup.command"
  ;;
*)
  print "usage: update.sh check | key | install"
  exit 2
  ;;
esac
