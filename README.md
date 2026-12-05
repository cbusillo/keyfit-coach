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
- **Thumb test**: rest the thumb on the lit ball, roll it a little, wait for a thumb key to light up,
  press it. Each of the 12 thumb keys comes up four times. Timing uses the keyboard's clock.
  On v1 only the 10° keys (Space, Backspace) are within comfortable reach, so the other ten are
  measured for the v2 placement rather than used for typing.
- **Camera**: watches the right hand from the side (an iPhone on a mount, used as the Mac's
  camera through Continuity Camera) with MediaPipe hand and pose tracking in the browser. It turns
  on only when you press Start camera, and no video is saved or sent; the page loads the MediaPipe
  library and models from their public hosts the first time. With every right-half key press and
  every right-ball roll it saves, for the hand on that key's side, the thumb's joint bends, the wrist's bend up and sideways, and
  where the thumb tip sits compared with resting on the ball. Results shows the medians per thumb
  key and for the ball. One side camera reads joint angles to within about 5 to 10 degrees;
  sideways wrist bend is rough from the side.
- **Second camera (iPad)**: the iPad, on its stand in front of the hands, opens its own page and
  runs the hand tracking itself; it sends only timestamped angles (thumb spread, a rough sideways
  wrist bend) to the Mac, and no video leaves it. Clocks are matched by quick round trips, so its
  angles line up with key presses. See [iPad access](#ipad-access).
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

## iPad access

iPad Safari allows the camera only on an HTTPS page it trusts, so the iPad reaches the coach through
an HTTPS proxy that forwards to plain HTTP on this Mac. It is off by default:

```bash
uv run keyfit-coach --ipad-url https://keyfit.example.com --ipad-listen 192.168.1.50:8766 --ipad-allow 192.168.1.2
```

- `--ipad-url` is the address the iPad opens. `--ipad-listen` is where the proxy reaches the Mac.
  `--ipad-allow` (repeatable, optional) accepts connections only from those addresses, such as the
  proxy's.
- The listener opens only while a two-camera session runs (Connect the iPad on the Camera tab)
  and closes on Disconnect the iPad. The session's six-digit code is kept in the data folder, so a
  restart of the coach reopens the same session and the iPad reconnects by itself; frames without
  the code are refused.
- It serves the iPad only `/web/remote.html`, `/web/app.css`, `/web/js/*`, `GET /api/time` and
  `POST /api/remote/frames`. That one upload carries the iPad's angles, its camera list and state,
  and a small preview for aiming (320 pixels wide, twice a second, kept only in memory on the Mac and
  never written to disk). Its reply carries the Mac's wishes (which camera, on or off) and the page
  version, so the iPad page reloads itself after an update, except during a lesson or thumb test.
- Set the iPad up once: open the link, press Start camera, and in Safari set Camera to Allow for the
  site (aA, Website Settings) so it never asks again. After that, start, stop and switch the iPad
  camera from the Mac's Camera tab. If Safari still wants a tap after a reload, the iPad shows one
  big button and the Mac says so.
- The proxy needs no WebSocket support: the iPad uses ordinary requests. Keep the proxy limited to the
  home network.
- The iPad page loads MediaPipe from its public hosts, so the iPad needs internet access.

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
