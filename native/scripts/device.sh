#!/bin/sh
# Builds, installs and runs KeyFit Camera on a paired iPhone or iPad from the command line, and collects its readings.
#   scripts/device.sh build <device>
#   scripts/device.sh install <device>
#   scripts/device.sh run <device> [app arguments, e.g. -lens wide -fps 120 -shutter 0.002 -autostart]
#   scripts/device.sh readings <device> <destination folder>
# <device> is the device's identifier (UDID) from `xcrun devicectl list devices`. Building for a device registers it
# with the team, so its first build needs Xcode signed in to the paid team's account.
set -eu
native="$(cd "$(dirname "$0")/.." && pwd)"
bundle=com.shinycomputers.keyfit.camera
derived="${KEYFIT_DERIVED_DATA:-$native/build}"
app="$derived/Build/Products/Debug-iphoneos/KeyFitCamera.app"

# The paid team, read from its distribution certificate so this repository never names it.
team() {
    security find-certificate -c "Apple Distribution" -p 2>/dev/null |
        openssl x509 -noout -subject 2>/dev/null |
        sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p'
}

case "${1:-}" in
build)
    "$native/scripts/fetch-models.sh"
    (cd "$native" && xcodegen generate --quiet)
    xcodebuild -project "$native/KeyFit.xcodeproj" -scheme KeyFitCamera -configuration Debug \
        -destination "id=$2" -derivedDataPath "$derived" -allowProvisioningUpdates \
        DEVELOPMENT_TEAM="$(team)" build -quiet
    echo "built $app"
    ;;
install)
    xcrun devicectl device install app --device "$2" "$app"
    ;;
run)
    device="$2"
    shift 2
    xcrun devicectl device process launch --device "$device" --terminate-existing --console -- "$bundle" "$@"
    ;;
readings)
    mkdir -p "$3"
    xcrun devicectl device copy from --device "$2" --domain-type appDataContainer \
        --domain-identifier "$bundle" --source Documents --destination "$3"
    ;;
*)
    sed -n '2,9p' "$0"
    exit 2
    ;;
esac
