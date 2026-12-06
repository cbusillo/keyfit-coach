#!/bin/bash
# Build the Thumb Fit firmware for one half and copy it to the board once it is in flashing mode.
# Usage: firmware/flash.sh left|right [--build-only]
# Flashing mode: left = hold the left thumb key at 210 deg (NAV) and press B; right = hold the right
# thumb key at 210 deg (SYM) and press the outer number key (-). Only the USB half can be flashed.
# SKIP_VERSION pins the build date, which VIA uses to decide whether the keymap stored on the board is still
# valid; without it every new build would reset the keymap to the default in keymaps/thumbfit/keymap.c.
set -euo pipefail
side="${1:?usage: flash.sh left|right [--build-only]}"
qmk_tree="${QMK_TREE:-/Volumes/Developer-Artifacts/host-caches/qmk_firmware}"
keyboard_dir="$(cd "$(dirname "$0")/thumbfit" && pwd)"
uf2="$qmk_tree/cosmos_thumbfit_thumbfit_${side}.uf2"

docker run --rm -v "$qmk_tree:/qmk_firmware" -v "$keyboard_dir:/qmk_firmware/keyboards/cosmos/thumbfit" \
  -w /qmk_firmware ghcr.io/qmk/qmk_cli qmk compile -e SKIP_VERSION=yes -kb cosmos/thumbfit -km "thumbfit_${side}"
echo "built $uf2"
[[ "${2:-}" == "--build-only" ]] && exit 0

# A flash can reset the keymap stored on the keyboard to the one built in here. On December 6 a branch cut before
# a layout change reverted six keys that way, so a real flash refuses a keymap.c that differs from main's.
# FLASH_ANY_KEYMAP=1 flashes anyway, for a change that is meant to alter the layout.
keymap="firmware/thumbfit/keymaps/thumbfit/keymap.c"
repo="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "${FLASH_ANY_KEYMAP:-}" != "1" ]]; then
  git -C "$repo" fetch -q origin main
  layers() { sed -n '/Raw matrix/,/^};/p'; }
  if ! diff <(git -C "$repo" show origin/main:"$keymap" | layers) <(layers < "$repo/$keymap") >/dev/null; then
    echo "refusing to flash: this keymap.c's layers differ from main's, and a flash can reset the keyboard to them." >&2
    echo "bring main into this branch first, or set FLASH_ANY_KEYMAP=1 if the layout change is intended." >&2
    exit 4
  fi
fi

echo "put the ${side} half in flashing mode now (waiting for /Volumes/RPI-RP2)"
until [[ -d /Volumes/RPI-RP2 ]]; do sleep 0.5; done
for attempt in 1 2 3 4 5; do
  if cp "$uf2" /Volumes/RPI-RP2/ 2>/dev/null; then echo "flashed the ${side} half"; exit 0; fi
  sleep 1
done
echo "copy to /Volumes/RPI-RP2 failed after 5 tries" >&2
exit 1
