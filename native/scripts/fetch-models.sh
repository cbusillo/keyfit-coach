#!/bin/sh
# Downloads the MediaPipe models the camera app bundles, and checks them against pinned hashes.
set -eu
models="$(cd "$(dirname "$0")/../Resources/Models" && pwd)"
fetch() {
    name="$1" url="$2" sha="$3"
    if [ ! -f "$models/$name" ] || ! echo "$sha  $models/$name" | shasum -a 256 -c - >/dev/null 2>&1; then
        curl -sSfL -o "$models/$name" "$url"
        echo "$sha  $models/$name" | shasum -a 256 -c - >/dev/null
    fi
}
fetch hand_landmarker.task \
    "https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task" \
    fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1
