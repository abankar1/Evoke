#!/usr/bin/env bash
# Regenerates App/Resources/Sounds from scratch. Needs only the Xcode Command Line Tools.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sounds="$root/App/Resources/Sounds"
work="$(mktemp -d "${TMPDIR:-/tmp}/soundforge.XXXXXX")"
trap 'rm -rf "$work"' EXIT

echo "Compiling SoundForge..."
swiftc -O "$root/Tools/SoundForge/main.swift" -o "$work/soundforge"

echo "Synthesizing..."
"$work/soundforge" "$work/wav" "$work/sounds.json"

echo "Converting to uncompressed CAF..."
mkdir -p "$work/caf"
# Uncompressed on purpose. Apple allows IMA4, but the Simulator's sound player stops it after about 50 ms, which
# leaves a notification all but silent. With no decoder involved, an alarm can't fail that way either.
find "$work/wav" -name '*.wav' -print0 | xargs -0 -P "$(sysctl -n hw.ncpu)" -I{} \
    sh -c 'afconvert -f caff -d LEI16 "$1" "$2/$(basename "$1" .wav).caf"' _ {} "$work/caf"

# The old library goes only now, so a failed run above leaves it intact.
mkdir -p "$sounds"
find "$sounds" -maxdepth 1 \( -name '*.caf' -o -name 'sounds.json' \) -delete
mv "$work"/caf/*.caf "$work/sounds.json" "$sounds/"

echo "Wrote $(find "$sounds" -name '*.caf' | wc -l | tr -d ' ') files to $sounds ($(du -sh "$sounds" | cut -f1))"
