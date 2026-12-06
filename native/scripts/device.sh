#!/bin/sh
# Builds and installs the KeyFit apps from the command line. Once running, the Mac app runs the cameras over the
# network, so these are for installing updates.
#   scripts/device.sh build <device>     (KeyFit Camera for that iPhone or iPad)
#   scripts/device.sh install <device>
#   scripts/device.sh start <device> [app arguments]   (launches it in front and returns; it keeps running)
#   scripts/device.sh status <device>   (locked or not, app installed, app running; changes nothing)
#   scripts/device.sh mac [app arguments, e.g. -sessions <folder>]   (builds the KeyFit Mac app and opens it)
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

# Exits non-zero with a plain instruction when the device is locked, since a locked device refuses every launch.
require_unlocked() {
    if xcrun devicectl device info lockState --device "$1" 2>&1 | grep -q "passcodeRequired: true"; then
        echo "Device locked: unlock it once and bring KeyFit Camera to the front. The app then keeps it awake." >&2
        exit 3
    fi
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
start)
    device="$2"
    shift 2
    require_unlocked "$device"
    xcrun devicectl device process launch --device "$device" --terminate-existing -- "$bundle" "$@"
    ;;
status)
    if xcrun devicectl device info lockState --device "$2" 2>&1 | grep -q "passcodeRequired: true"; then
        echo "locked: yes. Unlock it once and bring KeyFit Camera to the front; the app then keeps it awake."
    else
        echo "locked: no"
    fi
    if xcrun devicectl device info apps --device "$2" --bundle-id "$bundle" 2>&1 | grep -q "$bundle"; then
        echo "app installed: yes"
    else
        echo "app installed: no"
    fi
    if xcrun devicectl device info processes --device "$2" 2>&1 | grep -q "KeyFitCamera.app"; then
        echo "app running: yes"
    else
        echo "app running: no"
    fi
    ;;
mac)
    shift
    (cd "$native" && xcodegen generate --quiet)
    xcodebuild -project "$native/KeyFit.xcodeproj" -scheme KeyFit -configuration Debug \
        -destination "platform=macOS" -derivedDataPath "$derived" -allowProvisioningUpdates \
        DEVELOPMENT_TEAM="$(team)" build -quiet
    open -n "$derived/Build/Products/Debug/KeyFit.app" --args "$@"
    ;;
*)
    sed -n '2,12p' "$0"
    exit 2
    ;;
esac
