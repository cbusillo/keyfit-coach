# KeyFit native apps

The KeyFit coach runs as three apps that share one Swift package:

- **KeyFit** (Mac, `Mac/`): reads the keyboard's console and VIA interface, runs the cameras over the network,
  draws the keyboard with its live layer and lit targets, mirrors the screen on the keyboard's LEDs, records sessions,
  and runs the thumb test and Results.
- **KeyFit Camera** (iPhone and iPad, `Camera/`): captures at 120 fps, tracks both hands on the device, and sends
  numbers to the Mac: hand points, sound onsets from switch clicks, stats and power readings. A live preview picture
  is shown on the Mac only, never stored.
- **KeyFit Vision** (Vision Pro, `Vision/`): sends the headset's own hand tracking to the Mac as one more source.

Shared code with no UI is in `Packages/KeyFitKit/` (tested with `swift test`); `Shared/` holds the device apps'
power readings. `project.yml` is the XcodeGen project; the Xcode project is generated and not committed.

## Install on a new Mac

1. Xcode, signed in to the paid team's account (the first build for a device registers that device with the
   team), plus `brew install xcodegen`.
2. The hand models: `scripts/fetch-models.sh` downloads MediaPipe's hand model and checks its pinned hash. The Core ML
   versions for the Neural Engine are made from it by `uv run tools/convert_hand_models.py`.
3. The Mac app: `scripts/device.sh mac -sessions <folder> -firmware <keyfit-coach checkout>`. It builds and opens
   KeyFit. `-firmware` points at this repository, so the keyboard is drawn from `layout/` and `firmware/`, and the
   LED map and faulty-LED record are read from `firmware/`. Sessions default to `~/Documents/KeyFit Sessions`.
4. Each camera, once: `scripts/device.sh build <device>`, then `scripts/device.sh install <device>`, then open
   KeyFit Camera on the device and allow the camera (and the microphone on the front camera). `<device>` is the
   identifier (UDID) from `xcrun devicectl list devices`.
5. Approve it in the Mac window, or with `keyfit://approve?kind=iPhone` (the device must be unlocked). The Mac makes
   a key, puts it on the device through its pairing, and connects. Then give each camera its role:
   `keyfit://role?device=iPhone&role=above`, and the same with `front` for the iPad.

The device apps build optimized (Release): the Debug camera app spent about 40% of its CPU in unoptimized Swift.
Approved devices, roles and hand sides are kept in `~/Library/Application Support/KeyFit/`.

## Running it

Everything the window does can be done from the command line by opening a `keyfit://` link in the running app.
Always use `open -g`: plain `open -a` brings the app to the front and can start a second copy.

```bash
open -g -a KeyFit "keyfit://session/start"
open -g -a KeyFit "keyfit://start?device=iPhone&lens=wide&fps=120&shutter=0.001&iso=1600"
open -g -a KeyFit "keyfit://start?device=iPad&lens=wide&fps=120&shutter=0.002&iso=720&sound=true"
```

| Link | Does |
| --- | --- |
| `settings?sessions=<folder>&firmware=<checkout>` | Where sessions are saved and which keyfit-coach checkout holds the firmware files; stored and used from then on. |
| `session/start`, `session/stop`, `session/posture?typing=true` | Start or end a session folder; note the posture into it. |
| `start?device=…&<settings>`, `stop?device=…` | Start or stop a camera (`device=all` for every one). Settings below. |
| `role?device=…&role=above\|front\|headset`, `hands?device=…&right=left\|right` | A camera's role, and which side of its picture holds the right hand. |
| `keyboard/target?keys=13,0;6,2&also=…&labels=…` | Light keys on screen and on the keyboard for an instruction; no keys clears. |
| `thumb/start?rounds=4&purpose=measure&note=…`, `thumb/stop` | The thumb test. |
| `lesson/start`, `lesson/stop` | A lesson of about six minutes over the stages open now. |
| `baseline/start`, `baseline/stop` | The five-minute typing baseline on the old keyboard; scores go to `baseline-runs.jsonl` in the sessions folder. |
| `window/simulate?perSecond=1&seconds=1200` | Practice presses with nobody at the keyboard, for measuring press-window power. |
| `debug/picture?device=…&folder=…` | One picture and the hands found in it, written to the folder for an alignment check; never part of a session. |
| `leds/bringup?device=iPhone&build=v1` | The camera LED check (below); `save=0` only looks, `replay=<session>` re-places recorded sightings. |
| `leds/test?index=…` | Light one LED, or all of them. |
| `keymap/compare` | Compare the keyboard's stored keymap with the firmware files (reading only). |
| `approve?kind=…\|udid=…` | Approve a device. |
| `report?folder=…&roles=iPad:front,iPhone:above` | The session report for a recorded session. |

Camera settings, as link parameters or device launch arguments (`-fps 120`): `lens`, `fps`, `shutter`, `iso`,
`zoom`, `focus` (lock the lens position), `pickup`, `sound`, `previewWidth` and `previewQuality` (640 px at 0.7 by
default), `trackRate` (cap steady tracking), `trackCrop`, `trackWidth`, `engine` (`mediaPipe`, `neural` or `both`),
`measureSharpness`, `dimScreen`, `track`, `pressWindow` and `bufferWidth`. Any a device does not know is ignored,
and any it is not sent keeps its default.

`status.json` in the sessions folder is the app's state for agents: each device's link, camera, hands, focus and
preview, the keyboard and its view, the LED note, and the keymap comparison. Each session folder holds one JSON-lines
file per device, `keyboard.jsonl` with every console line, and `session.jsonl` with what the Mac asked for, clock
offsets and notes.

## The keyboard's LEDs

The Mac mirrors the screen on the keyboard: held keys green, the target orange, a soft tint per layer. The camera
LED check, run with nobody at the keyboard (about five minutes), finds which LED lights which key and which LEDs are
faulty. It lights each LED alone in red, green and blue, places it through the overhead camera's view of the layout,
then lights each half under load to catch LEDs that change colour or flicker. It writes the LED map and the build's
faulty LEDs, and runs by itself when the layout's design hashes change, so a new build is checked without a
reminder. Faulty LEDs are blocked in the one place every LED request goes through; only the check itself lights them.

## Fixtured devices stay hands-off

The cameras sit in fixed mounts, and nobody should need to touch them. Never drive them through macOS remote
view or iPhone Mirroring: either one blanks the camera ([docs/ios-camera.md](../docs/ios-camera.md)).

Set each device up once:

1. Settings, Display & Brightness, Auto-Lock: Never. The app keeps the screen awake while it runs, but a device
   whose app has stopped locks on its own schedule, and a locked device refuses every launch.
   `scripts/device.sh status <device>` then says `locked: yes` with what to do, and `scripts/device.sh start` stops
   with "Device locked: unlock it once and bring the KeyFit app to the front."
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
| Launch, with the device locked | Yes: it is refused ("device was not, or could not be, unlocked"). Keeping the app running (`scripts/device.sh start`) and Auto-Lock Never prevent it. |
| After a restart | Yes, once: iOS asks for the passcode before anything can launch. |
| Camera permission | Once per install, on the device. `deviceState` reports it, so the Mac knows when it is needed. |
| Reading results | No. Every reading streams to the Mac over the link and is written into the session there. |
