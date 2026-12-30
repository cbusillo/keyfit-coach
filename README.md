# keyfit-coach

Firmware and tools for the Thumb Fit split keyboard (v1). The coach that teaches the layout and
measures thumb-key placement is being rebuilt as a native app for the Mac, iPhone and iPad
([cbusillo/keyfit-coach#5](https://github.com/cbusillo/keyfit-coach/issues/5)); the earlier web
coach is gone.

## Firmware

On v1, Shift is the bottom key of each outer column and Enter is the right outer home key; `'`
moved up beside it, and `[` `]` are on the Sym layer. The left outer column is Cmd (home row), Tab (top
letter row) and Esc (number row), with `` ` `` on the Sym layer above Cmd. The 10° thumb keys tap Space and
Backspace and hold Nav and Sym. The other typing keys are on the thumbs too, chosen from the December 7
thumb test (least wrist movement first): left 260° Shift, 310° Tab, 110° Esc; right 310° Enter, 110°
Delete. The pinky Shift, Tab and Enter stay as well, for typing while the thumbs learn. The left ball is off (its motion still
reaches the console), and the right ball scrolls while `;` is held on the mouse layer. U and I slow down and speed up the pointer, or the scrolling while `;` is held.

`firmware/thumbfit` is the QMK keyboard folder (`cosmos/thumbfit`); the keymap is
`keymaps/thumbfit/keymap.c`, shared by both halves.

- Change the layout: edit `firmware/tools/gen_keymap.py`, then `uv run firmware/tools/gen_keymap.py`.
  It rewrites the keymap block and `firmware/matrix.json` (which matrix position each drawn key is).
- Build and flash the left half: `firmware/flash.sh left`, then hold the left thumb Nav key and
  press B. Only the USB half can be flashed; keymap changes need only the left.
- Read the console: the KeyFit Mac app (`native/`) shows the keyboard and records every console line into each
  session's `keyboard.jsonl`.

The console line formats are listed in the keymap above `housekeeping_task_user`.

## VIA

The firmware has VIA, so the keymap lives on the keyboard and can change without flashing.
`firmware/flash.sh` builds with `SKIP_VERSION=yes`, which keeps VIA from resetting the stored
keymap on a new build.

usevia.app works with the Thumb Fit: load `firmware/via.json` as a design definition (written by
`node firmware/tools/gen_via.mjs` from the keymap and layout). `firmware/keycodes.json` (written
by `uv run firmware/tools/gen_keycodes.py` from a QMK tree) maps keycode names to numbers.

## Layout

`layout/keys-*.json` are the key outlines from the Cosmos design links in `layout/design-hash-*.txt`,
written by `layout/export-keys.ts` (run it from a Cosmos-Keyboards checkout; the command is at the
top of the file). Re-export after the design changes.

### Making the case again

The case needs `work/thumb-fit` of [cbusillo/Cosmos-Keyboards](https://github.com/cbusillo/Cosmos-Keyboards/tree/work/thumb-fit),
because the design links use settings only that branch has. With [Bun](https://bun.sh), from this repository's folder:

```bash
git clone -b work/thumb-fit https://github.com/cbusillo/Cosmos-Keyboards.git ../cosmos
mkdir ../cosmos/.scratch
cp case/* layout/design-hash-*.txt layout/export-keys.ts ../cosmos/.scratch/
cd ../cosmos
make npm-install ci-setup build parts parts-simple keycaps-simple2
bun .scratch/export.ts .scratch/design-hash-right.txt right
bun .scratch/export.ts .scratch/design-hash-left.txt left
```

Each run writes both halves. The right half comes from `right`, the left half from `left`: they differ in how far the thumb
keys sit from the ball.

`case/design.ts` makes a new design link from a hand scan and `case/base-design.txt`, and `case/check.ts` looks for parts that
collide. The hand scan is private and is not in this repository.

## Cameras

[docs/ios-camera.md](docs/ios-camera.md): macOS remote view and iPhone Mirroring blank the iPhone
and iPad cameras.

## Tests

```bash
node --test firmware/tools/via/*.test.mjs
```
