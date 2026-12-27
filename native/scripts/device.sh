#!/bin/sh
# Builds and installs the KeyFit apps from the command line. Once running, the Mac app runs the cameras over the
# network, so these are for installing updates.
#   scripts/device.sh build <device>     (KeyFit Camera for an iPhone or iPad, KeyFit Vision for a Vision Pro)
#   scripts/device.sh install <device>
#   scripts/device.sh start <device> [app arguments]   (launches it in front and returns; it keeps running)
#   scripts/device.sh status <device>   (locked or not, app installed, app running; changes nothing)
#   scripts/device.sh mac-install   (builds the KeyFit Mac app and puts it at $KEYFIT_MAC_APP; one that is running is restarted, but never while it is in use)
#   scripts/device.sh mac   (mac-install, then opens the installed app; its sessions and firmware folders are set once
#                            with keyfit://settings?sessions=<folder>&firmware=<keyfit-coach checkout> and stored)
#   scripts/device.sh check   (builds all three apps unsigned, to check a change; installs nothing)
# <device> is the device's identifier (UDID) from `xcrun devicectl list devices`. Building for a device registers it
# with the team, so its first build needs Xcode signed in to the paid team's account.
# Only the installed Mac app ($KEYFIT_MAC_APP, default ~/Applications/KeyFit.app) stays known to macOS: every other
# Mac build is taken out of Launch Services when it finishes, because a second copy with the same identity made macOS
# drop KeyFit's Input Monitoring request on December 7.
set -eu
native="$(cd "$(dirname "$0")/.." && pwd)"
derived="${KEYFIT_DERIVED_DATA:-$native/build}"
installed="${KEYFIT_MAC_APP:-$HOME/Applications/KeyFit.app}"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# Builds a Mac app into $derived and takes it out of Launch Services at once, whatever happens to the build after.
build_mac() {
    trap '"$lsregister" -u "$derived/Build/Products/Debug/KeyFit.app" 2>/dev/null || true' EXIT
    (cd "$native" && xcodegen generate --quiet)
    xcodebuild -project "$native/KeyFit.xcodeproj" -scheme KeyFit -configuration Debug \
        -destination "generic/platform=macOS" -derivedDataPath "$derived" "$@" build -quiet
}

# Copies the built Mac app over the installed one and registers only that copy.
install_mac() {
    # Optimized: unoptimized, reading the devices' frames took a whole core and the pictures fell a second behind.
    build_mac -allowProvisioningUpdates DEVELOPMENT_TEAM="$(team)" SWIFT_OPTIMIZATION_LEVEL=-O SWIFT_COMPILATION_MODE=wholemodule
    mkdir -p "$(dirname "$installed")"
    running=
    if pgrep -x KeyFit >/dev/null; then
        running=yes
        require_idle
        osascript -e 'tell application id "com.shinycomputers.keyfit" to quit'
        for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do pgrep -x KeyFit >/dev/null || break; sleep 0.5; done
    fi
    rsync -a --delete "$derived/Build/Products/Debug/KeyFit.app/" "$installed/"
    "$lsregister" -f "$installed"
    [ -z "$running" ] || open -g -a "$installed"
    echo "installed $installed"
}

# Stops here while a lesson, test or recording is under way, or when KeyFit has not said lately what it is doing.
require_idle() {
    status="$(defaults read com.shinycomputers.keyfit sessionsFolder 2>/dev/null || echo "$HOME/Documents/KeyFit Sessions")/status.json"
    python3 - "$status" <<'PY' || { echo "KeyFit is in use, or not answering: built, not installed." >&2; exit 4; }
import json, sys, time
status = json.load(open(sys.argv[1]))
sys.exit(1 if status.get("busy", True) or status.get("session") or time.time() - status["macMs"] / 1000 > 12 else 0)
PY
}

# Which app a device runs: KeyFit Vision on a Vision Pro, KeyFit Camera on an iPhone or iPad.
pick_app() {
    if xcrun devicectl device info details --device "$1" 2>/dev/null | grep -qi "platform: visionOS"; then
        scheme=KeyFitVision bundle=com.shinycomputers.keyfit.vision
        app="$derived/Build/Products/Release-xros/KeyFitVision.app"
    else
        scheme=KeyFitCamera bundle=com.shinycomputers.keyfit.camera
        app="$derived/Build/Products/Release-iphoneos/KeyFitCamera.app"
    fi
}

# The paid team, read from its distribution certificate so this repository never names it.
team() {
    security find-certificate -c "Apple Distribution" -p 2>/dev/null |
        openssl x509 -noout -subject 2>/dev/null |
        sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p'
}

# Exits non-zero with a plain instruction when the device is locked, since a locked device refuses every launch.
require_unlocked() {
    if xcrun devicectl device info lockState --device "$1" 2>&1 | grep -q "passcodeRequired: true"; then
        echo "Device locked: unlock it once and bring the KeyFit app to the front. The app then keeps it awake." >&2
        exit 3
    fi
}

case "${1:-}" in
build | install | start | status) pick_app "$2" ;;
esac

case "${1:-}" in
build)
    [ "$scheme" = KeyFitCamera ] && "$native/scripts/fetch-models.sh"
    (cd "$native" && xcodegen generate --quiet)
    # Optimized: the Debug build spent about 40% of the camera app's CPU in unoptimized Swift (December 6).
    xcodebuild -project "$native/KeyFit.xcodeproj" -scheme "$scheme" -configuration Release \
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
        echo "locked: yes. Unlock it once and bring the KeyFit app to the front."
    else
        echo "locked: no"
    fi
    if xcrun devicectl device info apps --device "$2" --bundle-id "$bundle" 2>&1 | grep -q "$bundle"; then
        echo "app installed: yes"
    else
        echo "app installed: no"
    fi
    if xcrun devicectl device info processes --device "$2" 2>&1 | grep -q "$(basename "$app")"; then
        echo "app running: yes"
    else
        echo "app running: no"
    fi
    ;;
mac-install)
    install_mac
    ;;
mac)
    shift
    install_mac
    open -n "$installed" --args "$@"
    ;;
check)
    "$native/scripts/fetch-models.sh"
    build_mac CODE_SIGNING_ALLOWED=NO
    for scheme in KeyFitCamera:iOS KeyFitVision:visionOS; do
        xcodebuild -project "$native/KeyFit.xcodeproj" -scheme "${scheme%%:*}" -configuration Debug \
            -destination "generic/platform=${scheme#*:}" -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO build -quiet
    done
    echo "built all three apps"
    ;;
*)
    awk 'NR > 1 && /^#/ { print; next } NR > 1 { exit }' "$0"
    exit 2
    ;;
esac
