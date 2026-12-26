#!/bin/bash
# Sends one keyfit:// command to the KeyFit app that is already running, without touching its window.
#   scripts/link.sh 'keyfit://stills?device=iPad&folder=/tmp/x&every=5'
set -euo pipefail
[[ "${1:-}" == keyfit://* ]] || { echo "usage: link.sh keyfit://..." >&2; exit 2; }
osascript -l JavaScript - "$1" >/dev/null <<'EOF'
ObjC.import('Foundation')
function run(arguments) {
    $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately('com.shinycomputers.keyfit.link', arguments[0], $(), true)
}
EOF
