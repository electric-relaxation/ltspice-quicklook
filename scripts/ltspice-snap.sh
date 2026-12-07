#!/bin/zsh
# Captures LTspice's rendering of each file into Fixtures/reference/<name>.png via the LTspiceSnap helper.
#   scripts/ltspice-snap.sh Fixtures/calibration/*.asc
# Files are copied (with local .asy symbols and .plt/.raw companions) to a scratch folder first, so LTspice
# never touches the originals and the helper never needs access to ~/Documents or iCloud Drive.
set -euo pipefail
cd "${0:A:h}/.."
APP=~/Library/Developer/LTspiceQuickLook/LTspiceSnap.app
[[ -d "$APP" ]] || scripts/build-snap.sh >/dev/null
mkdir -p ~/Library/Developer/LTspiceQuickLook/snap Fixtures/reference
work=$(mktemp -d ~/Library/Developer/LTspiceQuickLook/snap/run.XXXXXX)
copies=()
for f in "$@"; do
  src=${f:A}
  cp "$src" "$work/"
  for companion in "${src:r}".{plt,raw}(N); do cp "$companion" "$work/"; done
  for symbol in "${src:h}"/*.asy(N); do [[ -e "$work/${symbol:t}" ]] || cp "$symbol" "$work/"; done
  copies+=("$work/${src:t}")
done
open -W -n "$APP" --args "$work/out" "${copies[@]}"
cat "$work/out/snap.log"
for png in "$work/out"/*.png(N); do mv "$png" Fixtures/reference/; done
