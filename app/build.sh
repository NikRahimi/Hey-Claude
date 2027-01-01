#!/bin/zsh
# Builds "Hey Claude.app". Usage: app/build.sh <output folder>
set -e
output="${1:?output folder}"
output="${output:A}"
cd "$(dirname "$0")"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
bundle="$work/Hey Claude.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$output"
cp Info.plist "$bundle/Contents/Info.plist"
cp claude-logo.svg update.sh Assets.car "$bundle/Contents/Resources/"
cp -R voices "$bundle/Contents/Resources/voices"

swiftc -O -swift-version 5 -enable-bare-slash-regex -parse-as-library \
  -target "$(uname -m)-apple-macos14.0" \
  -o "$bundle/Contents/MacOS/HeyClaude" \
  Settings.swift Engine.swift Glass.swift Pill.swift Updater.swift ElevenLabs.swift SettingsView.swift HeyClaudeApp.swift

# macOS 26 and later uses the layered icon in Assets.car (see icon/). This one is for
# earlier versions.
swiftc -o "$work/make_icon" make_icon.swift
"$work/make_icon" "$work/AppIcon.iconset" claude-logo.svg
iconutil -c icns -o "$bundle/Contents/Resources/AppIcon.icns" "$work/AppIcon.iconset"

codesign --force --sign - "$bundle"
rm -rf "$output/Hey Claude.app"
cp -R "$bundle" "$output/"
