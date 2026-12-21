#!/usr/bin/env bash
set -euo pipefail

echo "=== LuminaKit Zero-Audio Static Guard ==="

AUDIO_FILES=$(find . \
  -path './.git' -prune -o \
  -path './.build*' -prune -o \
  -path './dist' -prune -o \
  -type f \( \
    -iname '*.wav' -o -iname '*.mp3' -o -iname '*.caf' -o \
    -iname '*.m4a' -o -iname '*.aiff' -o -iname '*.ogg' -o \
    -iname '*.flac' -o -iname '*.aac' \
  \) -print)

if [ -n "$AUDIO_FILES" ]; then
  echo "ERROR: Forbidden audio asset files detected:"
  echo "$AUDIO_FILES"
  exit 1
fi

FORBIDDEN_REGEX='AVAudioPlayer|AVAudioEngine|AVAudioSession|AudioServicesPlaySystemSound|AudioServicesPlayAlertSound|AudioToolbox|UNNotificationSound|SystemSoundID|NSSound'

SEARCH_DIRS=()
[ -d "Sources" ] && SEARCH_DIRS+=("Sources")
[ -d "Demo" ] && SEARCH_DIRS+=("Demo")

if [ "${#SEARCH_DIRS[@]}" -gt 0 ]; then
  MATCHES=$(grep -rnE "$FORBIDDEN_REGEX" "${SEARCH_DIRS[@]}" || true)
  if [ -n "$MATCHES" ]; then
    echo "ERROR: Forbidden audio API references detected:"
    echo "$MATCHES"
    exit 1
  fi
fi

echo "PASS: Zero audio assets and zero forbidden audio API references."
