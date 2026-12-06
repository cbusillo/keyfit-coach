# KeyFit native app

KeyFit Camera runs on the iPhone and iPad that watch the hands. It captures with AVFoundation, tracks the hand
with MediaPipe Tasks Vision on the device, and writes readings as JSON lines. The Mac app comes in a later slice
([cbusillo/keyfit-coach#5](https://github.com/cbusillo/keyfit-coach/issues/5)).

- `Camera/`: the iOS app (SwiftUI).
- `Packages/KeyFitKit/`: shared code with no UI (thumb angles, frame timing), tested with `swift test`.
- `project.yml`: the XcodeGen project; the Xcode project is generated and not committed.
- `scripts/fetch-models.sh`: downloads the MediaPipe hand model and checks its pinned hash.
- `scripts/device.sh`: everything from the command line, below.

## From the command line

`<device>` is the identifier (UDID) from `xcrun devicectl list devices`.

```bash
scripts/device.sh status <device>
scripts/device.sh build <device>
scripts/device.sh install <device>
scripts/device.sh run <device> -lens wide -fps 60 -autostart
scripts/device.sh readings <device> <folder>
```

- `status` changes nothing: it says whether the device is locked, and whether the app is installed and running.
- `build` reads the team from the local Apple Distribution certificate, so the repository never names it. The
  first build for a device registers it with the team.
- `run` stops any running copy, launches the app in front and streams its console. Arguments set the camera:
  `-lens wide|ultraWide|telephoto|dual|dualWide|triple`, `-fps 30|60|120|240`, `-shutter <seconds>`,
  `-iso <value>`, `-zoom <factor>`, `-autostart`.
- The app prints a `deviceState` line at launch and on every change (camera access, locked or not, in front or
  not), an `inventory` line with every rear lens and its formats, and a `stats` line each second (frame rate,
  drops, jitter, shutter and ISO actually applied, zoom, brightness, tracking rate and time). Tracked frames go
  only to the readings file, which `readings` copies to the Mac.

## Fixtured devices stay hands-off

The cameras sit in fixed mounts, and nobody should need to touch them. Never drive them through macOS remote
view or iPhone Mirroring: either one blanks the camera ([docs/ios-camera.md](../docs/ios-camera.md)).

Set each device up once:

1. Settings, Display & Brightness, Auto-Lock: Never. A locked device refuses every launch; `status` shows it as
   `passcodeRequired: true`.
2. Keep it on power.
3. Developer Mode on (Settings, Privacy & Security), needed for development builds.
4. Open KeyFit Camera once and allow the camera. The answer survives updates; deleting the app resets it.
5. Optional, not yet tested with remote installs: Guided Access (Settings, Accessibility) on KeyFit Camera keeps
   the device on the app. Leave it off until an install and a launch from the Mac are shown to work under it.

What needs a touch, as observed on December 5, 2026 (iPhone 16 Pro and iPad Pro, iOS 27.3):

| Step | Touch needed? |
| --- | --- |
| Build and sign | No. The first build for a device needs Xcode signed in to the team on the Mac, not the device. |
| Install or update | No (`devicectl device install`, both devices). |
| Launch, with the device unlocked | No. The app comes to the front by itself, from the background too. |
| Launch, with the device locked | Yes: it is refused ("device was not, or could not be, unlocked"). Auto-Lock Never prevents it. |
| After a restart | Yes, once: iOS asks for the passcode before anything can launch. |
| Camera permission | Once per install, on the device. `deviceState` reports it, so the Mac knows when it is needed. |
| Reading results | No (`devicectl device copy from`). |
