# keyfit-coach

Teaches the Thumb Fit split keyboard (v1) by doing, and measures where the thumb keys should go on v2.

## Start it

1. Plug in the left half (it is the USB half).
2. Run:

   ```bash
   uv run keyfit-coach --reload
   ```

   Chrome opens at <http://localhost:8765/web/>. Click **Connect keyboard** once and pick
   "Thumb Fit"; after that the page finds it by itself.

With `--reload` the coach restarts itself when its Python code changes, and open pages reload
themselves when the page, keymap or layout files change. Neither happens while a camera, a lesson
or the thumb test is running: the page says an update is ready and reloads when you stop.

The page shows both halves to scale, the active layer, and every key you press, all read from the
keyboard's own console. Nothing types into the page.

- **Learn**: one action at a time (Space, Enter, Backspace, capitals, click, scroll, then Tab, Esc,
  Delete, arrows and symbols). The key to press glows; a blue glow marks the key to hold first.
  Slow or missed actions come back more often, and a new action is added once the current ones are
  quick and accurate.
- **Thumb test**: the right thumb starts on the ball; the left thumb starts holding its 10° key, and
  for the left the time from letting go to pressing is saved too. The next key shows dimly, then Go
  lights it, so the time measures reaching rather than searching. Right and left blocks take turns.
  Results ranks keys by median press time with the middle half of times and the first-try rate
  beside it, and says "not enough yet" under 12 presses per key; it also lists which key was hit
  when another was aimed at. On v1 only the 10° keys (Space, Backspace) are within comfortable reach,
  so the other ten are measured for the v2 placement rather than used for typing. The v2 thumb keys
  are chosen after three days of thumb tests.
- **Camera check**: 20 identical presses of the right 10° key. Results compares how much each camera
  angle varies across them with how much thumb keys differ, and says whether the cameras are steady
  enough to rank keys. Do it before the first thumb test with cameras.
- **Every result** carries the physical key, the layout in use (a short fingerprint of the keymap),
  the setup note typed in the header (tent, caps), and whether it was practice or a measurement.
- **Hold keys**: a key that types one thing when tapped and switches layer when held (such as hold
  Space for Nav) is counted while the coach is connected: uses, holds, and likely misfires (a hold
  followed by Backspace within a second). Only those totals are kept.
- **Cameras**: two views of the hand under test, each from a phone or tablet running the coach's
  camera page (`/camera`). Each device tracks the hand itself with MediaPipe hand and pose tracking
  in Safari and sends only timestamped angles to the Mac; see
  [reaching the coach](#reaching-the-coach-from-chrome-and-the-ipad). Each turns on only when
  started, and no video is saved; the pages load the MediaPipe library and models from their public
  hosts the first time.
  - **From above** (usually the iPhone, on its mount over the right half): the thumb's spread and
    bends and the wrist's sideways bend, with the thumb, the ball and the thumb keys in one picture.
  - **From the front** (usually the iPad, on its stand beyond the keyboard, raised a little and
    tilted down 20 to 30 degrees at the half under test): the thumb tip's height compared with
    resting on the ball, and the thumb's bends.

  On the Mac each device is set to a view and to watch the right or left hand (or both, using the
  shoulders to tell them apart). With every key press on the watched hand's side and every
  right-ball roll, the angles from both cameras are saved; Results shows the medians per thumb key
  and for the ball, each angle from the camera that sees it best. Without a calibration board each
  angle is within about 5 to 10 degrees, and the wrist's upward bend is rough from either view.
- **Results**: thumb keys ranked per half (colored on the drawing, green best) and lessons slowest
  first. `uv run keyfit-coach report` prints the same in a terminal.

Every result is appended to `~/Library/Application Support/keyfit-coach/trials.jsonl`
(`KEYFIT_COACH_DATA` changes the folder).

## Firmware

On v1, Shift is the bottom key of each outer column and Enter is the right outer home key; `'`
moved up beside it, and `[` `]` are on the Sym layer. The left ball is off (its motion still
reaches the console for the coach), and the right ball scrolls while `;` is held on the mouse layer.

`firmware/thumbfit` is the QMK keyboard folder (`cosmos/thumbfit`); the keymap is
`keymaps/thumbfit/keymap.c`, shared by both halves. The coach reads that file directly, so the page
always shows what the firmware does.

- Change the layout: edit `firmware/tools/gen_keymap.py`, then `uv run firmware/tools/gen_keymap.py`.
  It rewrites the keymap block and `firmware/matrix.json` (which matrix position each drawn key is).
- Build and flash the left half: `firmware/flash.sh left`, then hold the left thumb Nav key and
  press B. Only the USB half can be flashed; keymap changes need only the left.
- Read the raw console: `uv run firmware/tools/console.py 30`.

The console line formats are listed in the keymap above `housekeeping_task_user`.

## Reaching the coach from Chrome and the iPad

Started with the network options, the coach is also served at one HTTPS address on the home
network, through a proxy that forwards to plain HTTP on this Mac. The same address opens the full
coach in Chrome on the Mac (`/`) and the camera page for the iPhone and iPad (`/camera`; `/ipad`
still works):

```bash
uv run keyfit-coach --reload --ipad-url https://keyfit.example.com --ipad-listen 192.168.1.50:8766 --ipad-allow 192.168.1.2
```

- `--ipad-url` is that HTTPS address. `--ipad-listen` is where the proxy reaches the Mac, and it is
  open whenever the coach runs with these options. `--ipad-allow` (repeatable, optional) accepts
  connections only from those addresses, such as the proxy's.
- Every device is paired once. A device that is not paired sees only the pairing page, which asks
  the Mac and shows a name such as "iPad 47". The coach page on the Mac (`http://localhost:8765/`,
  or any paired device) shows "iPad 47 wants to use the coach" with Allow and Deny. Requests last
  ten minutes. As a fallback the pairing page takes the six-digit code shown on the coach page
  (Camera tab, Paired devices) and printed when the coach starts; a code works once and lasts ten
  minutes, and a few wrong guesses lock it for a minute. A device stays paired (a cookie) until it
  is unpaired there. `http://localhost:8765` is always trusted and needs no pairing.
- The proxy needs no WebSocket support: everything is ordinary requests. Keep it limited to the home
  network. Pages load MediaPipe from its public hosts, so they need internet access.
- Each camera device tracks the hand itself and sends only timestamped angles, its camera list and
  a small preview for aiming (320 pixels wide, twice a second, kept only in memory on the Mac). The
  Mac starts, stops and switches each device's camera and sets its view and the hand it watches; the
  camera page reloads itself after an update (never during a lesson or thumb test) and reconnects
  after restarts.
- Set each device up once: open `/camera`, allow it on the Mac, add it to the Home Screen and open it
  from there, set Camera to Allow for the site (aA, Website Settings), set Auto-Lock to Never and
  keep it on power. If Safari still wants a tap after some event, the device shows one big button
  and the Mac says so.
- The cameras do not use Continuity Camera: Chrome often does not see the iPhone until another app
  has opened it, and it drops out.

## Changing keys without flashing (VIA)

The firmware has VIA, so the keymap lives on the keyboard and can change without flashing. The
coach reads the keys from the keyboard once it is connected ("keys read from the keyboard" in the
header) and keeps your approved layout in `approved-layout.json` in the data folder. If the keyboard
ever comes back different, for example after a firmware update, the page offers **Restore my
layout**. `firmware/flash.sh` builds with `SKIP_VERSION=yes`, which keeps VIA from resetting the
stored keymap on a new build.

A proposed change goes in `proposal.json` in the same folder. The page shows it, and nothing
changes on the keyboard until you confirm:

```json
{"title": "Shift to the outer columns", "why": ["Thumb test: 110 degrees is slowest."],
 "changes": [{"layer": "BASE", "row": 2, "col": 0, "code": "KC_LSFT"}]}
```

usevia.app also works: load `firmware/via.json` as a design definition (written by
`node firmware/tools/gen_via.mjs`). `firmware/keycodes.json` (written by
`uv run firmware/tools/gen_keycodes.py` from a QMK tree) maps keycode names to numbers.

## Layout

`layout/keys-*.json` are the key outlines from the Cosmos design links in `layout/design-hash-*.txt`,
written by `layout/export-keys.ts` (run it from a Cosmos-Keyboards checkout; the command is at the
top of the file). Re-export after the design changes.

## Tests

```bash
uv run pytest -q
```

```bash
node --test web/test/*.test.js
```
