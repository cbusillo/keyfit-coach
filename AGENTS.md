# KeyFit coach Agent Guide

Only session-start facts that are easy to miss belong here.

Read the Director's [overall direction](https://github.com/cbusillo/direction/blob/main/DIRECTION.md)
first, then this repository's [DIRECTION.md](DIRECTION.md) when it exists. Those files own
purpose, work order, and stop boundaries; they take precedence over issues,
plans, and other docs.

`AGENTS.md` is the only agent-instruction file. Keep any nested instructions
in an `AGENTS.md` too.

## What this repository holds

The Thumb Fit split keyboard's QMK firmware, its tools, and the key layout. The coach that teaches
the layout and measures thumb-key placement is being rebuilt as a native app
([cbusillo/keyfit-coach#5](https://github.com/cbusillo/keyfit-coach/issues/5)).
Evidence: [README.md](README.md).

## Repo facts

- The firmware keymap, `firmware/matrix.json` and `layout/keys-*.json` are the one
  source of the layout. Never copy keycodes or positions into other code.
- `firmware/tools/gen_keymap.py` writes the keymap block and `firmware/matrix.json`;
  edit the generator, not its output. `firmware/via.json` is written by
  `firmware/tools/gen_via.mjs`; a test checks they agree.
- With VIA, the live keymap is on the keyboard. Never write keys over VIA without the
  Director's confirmation.
- The repository is public: never commit results, recordings, hand scans or anything
  about the Director's health. Never store or send camera video unless the Director
  approves a specific recording.
- Never drive the iPhone or iPad cameras through macOS remote view or iPhone Mirroring;
  it blanks them ([docs/ios-camera.md](docs/ios-camera.md)).
- Flash only the USB (left) half, and only when the Director has put it in
  flashing mode or asked.
- Screens follow [docs/design.md](docs/design.md): plain labels typists know, and pictures before sentences.
- Use `.github/github.json` for repo commands and quality gates.

## Tests

Follow the shared Tests rules in the global agent instructions
([`instructions/global.md`](https://github.com/cbusillo/codex-skills/blob/main/instructions/global.md#tests)).
Python follows the shared [Python style](https://github.com/cbusillo/codex-skills/blob/main/skills/references/python-odoo-style.md);
the VIA tool is plain ES modules with no build step, formatted with Prettier.
