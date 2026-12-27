# KeyFit native apps

The KeyFit coach runs as three apps that share one Swift package:

- **KeyFit** (Mac, `Mac/`): reads the keyboard's console and VIA interface, runs the cameras over the network,
  draws the keyboard with its live layer and lit targets, mirrors the screen on the keyboard's LEDs, records sessions,
  and runs the thumb test and Results.
- **KeyFit Camera** (iPhone and iPad, `Camera/`): tracks both hands on the device and sends
  numbers to the Mac: hand points, sound onsets from switch clicks, stats and power readings. A live preview picture
  is shown on the Mac only, never stored, but for the wrist check's four pictures: it asks first, and they go after a day.
- **KeyFit Vision** (Vision Pro, `Vision/`): sends the headset's own hand tracking to the Mac as one more source.

Shared code with no UI is in `Packages/KeyFitKit/` (tested with `swift test`); `Shared/` holds the device apps'
power readings. `project.yml` is the XcodeGen project; the Xcode project is generated and not committed.

## Install on a new Mac

1. Sign in to the paid team in Xcode and install XcodeGen (`brew install xcodegen`). The build script reads the
   team ID from an Apple Distribution certificate in your Mac's keychain. The first build for a device registers
   it with the team.
2. From `native/`, run `scripts/device.sh mac` to build, install and open KeyFit. Quit KeyFit before running this
   command again. Set the firmware checkout once in the app with a settings link. Replace the example path with yours.

   ```bash
   open -g -a KeyFit 'keyfit://settings?firmware=/Users/you/Developer/keyfit-coach'
   ```

   Encode spaces in paths as `%20`. The app draws the keyboard from the checkout's `layout/` and `firmware/`
   files. Sessions default to `~/Documents/KeyFit Sessions`. The app looks for LED records in the sessions folder
   first, then in the checkout's `firmware/` folder.
3. Run `scripts/device.sh build <device>` and then `scripts/device.sh install <device>`, where `<device>` is the
   identifier (UDID) from `xcrun devicectl list devices`. The camera build fetches and verifies the MediaPipe model.
   The Core ML models are in the checkout.
4. On an iPhone or iPad, open KeyFit Camera and allow the camera. Allow the microphone on the front camera if you
   will measure switch clicks. On a Vision Pro, open KeyFit Vision and allow hand tracking.
5. With the device unlocked, approve it from the Mac window or use `keyfit://approve?kind=iPhone`,
   `keyfit://approve?kind=iPad` or `keyfit://approve?kind=Vision%20Pro`. Give it the `above`, `front` or `headset`
   role with a link such as `keyfit://role?device=Vision%20Pro&role=headset`.

The device apps build optimized (Release): the Debug camera app spent about 40% of its CPU in unoptimized Swift.
Approved devices, roles and hand sides are kept in `~/Library/Application Support/KeyFit/`.

## Running it

Everything the window does can be done from the command line by opening a `keyfit://` link in the running app.
Use `open -g` to keep the app in the background. In `device=`, use the device name shown in the Mac window and
encode spaces as `%20`.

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
| `role?device=…&role=above\|front\|headset`, `hands?device=…&right=left\|right` | Set a device's role or tell a camera which side holds the right hand. Add `divide=…` to move the dividing line from the middle of the picture. |
| `keyboard/target?keys=13,0;6,2&also=…&labels=…` | Light keys for an instruction. The `keys` form accepts `also` and `labels`. Use `row=13&col=0` for a single key, or omit the keys to clear them. |
| `thumb/start?rounds=4&purpose=measure&note=…`, `thumb/stop` | The thumb test. |
| `hold/start?question=shift\|command`, `hold/stop` | Compares two ways to use Shift or Command, held or tapped, before anything is moved: ten letters with each, twice, every try starting from F. Results go to `hold-tests.jsonl` in the sessions folder. |
| `begin?activity=…`, `halt` | Get what it needs ready, opening KeyFit on devices that are unlocked, then start what the coach suggests next, or a named activity (`lesson`, `logiTest`, `splitTest`, `wristCheck`, `compareShift`, `compareCommand`, `compareArrows`), and stop whatever runs. The headset can ask for these two and nothing else. |
| `lesson/start`, `lesson/stop` | A lesson of about six minutes over the stages open now. |
| `lesson/blanks?on=1\|0` | Leave letters already learned blank on the keyboard picture until their light comes. Off at first. |
| `lesson/light?rule=own\|growing` | When keys light up: after half as long again as each usually takes, or later after every clean try. `growing` at first. |
| `typing/start?keyboard=logi\|split`, `typing/stop` | The typing test: 15 short sentences on the old keyboard or the split one, with speed, mistakes left in and erased, and on the split one a finger report from the headset. Results go to `typing-tests.jsonl` in the sessions folder. |
| `window/simulate?perSecond=1&seconds=1200` | Practice presses with nobody at the keyboard, for measuring press-window power. |
| `debug/picture?device=…&folder=…` | One picture and the hands found in it, written to the folder for an alignment check; never part of a session. |
| `leds/bringup?device=iPhone&build=v1` | Run the camera LED check. Use `save=0` to look only, `replay=<session folder path>` to re-place recorded sightings or `indices=0-5,9` to check selected LEDs. |
| `leds/test?index=…` | Light one LED, or all of them. |
| `keymap/compare` | Compare the keyboard's stored keymap with the firmware files (reading only). |
| `approve?kind=…\|udid=…` | Approve a device. |
| `report?folder=…&roles=iPad:front,iPhone:above` | The session report for a recorded session. |

Each `start` link uses the settings in that link and resets omitted settings to their defaults. The same settings
can be passed as device launch arguments (`-fps 120`). They include `lens`, `fps`, `shutter`, `iso`, `zoom`, `focus`,
`pickup`, `sound`, `previewWidth`, `previewQuality`, `trackRate`, `trackCrop` (comma-separated x, y, width and height
as fractions from 0 to 1 of the frame), `trackWidth`, `engine` (`mediaPipe`, `neural` or `both`), `measureSharpness`,
`dimScreen`, `track`, `pressWindow` (milliseconds before and after a press, separated by a comma) and `bufferWidth`.
The camera's `-autostart` launch flag starts capture when the app opens.

`status.json` in the sessions folder is the app's state for agents: each device's link, camera, hands, focus and
preview, the keyboard and its view, the LED note, and the keymap comparison. Each session folder holds one JSON-lines
file per device, `keyboard.jsonl` with every console line, and `session.jsonl` with what the Mac asked for, clock
offsets and notes.

## The keyboard's two halves

Each half has its own firmware, keymap and speeds, and uses them while the cable is in it. **Keyboard settings** in the window says
when one is behind the files, sets the pointer and scroll speeds on both, and turns the left ball's scrolling on or off. **Apply**
writes the layout to both halves. **Update** flashes the half with the cable once `firmware/flash.sh left --build-only` and
`right --build-only` have built it; a half with firmware from before December 26, 2026 has to be flashed by `flash.sh` first.

## The typing log

Off until someone turns on **Record my typing** in the window or the menu bar; no link can turn it on. It needs macOS's Input
Monitoring permission. Every key on every keyboard is kept with its time and the app in front, encrypted, for 30 days in
`~/Library/Application Support/KeyFit/typing-log`. The Keychain gives the key to KeyFit alone. Counts made from it go to
`typing-counts.json` in the sessions folder and stay. They are totals: nothing longer than a pair of letters, and no pair
typed only a few times, so no text can be read back.

It pauses for password boxes, for password apps, and while a terminal on this Mac takes a line it does not show, as `sudo`
and `ssh` do. It cannot tell when another computer asks for a password over ssh, or a program that reads key by key does:
**Forget the last 5 minutes** is for that.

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
