# KeyFit coach Agent Guide

Only session-start facts that are easy to miss belong here.

Read the Director's [overall direction](https://github.com/cbusillo/direction/blob/main/DIRECTION.md)
first, then this repository's [DIRECTION.md](DIRECTION.md) when it exists. Those files own
purpose, work order, and stop boundaries; they take precedence over issues,
plans, and other docs.

`AGENTS.md` is the only agent-instruction file. Keep any nested instructions
in an `AGENTS.md` too.

## What KeyFit coach does

KeyFit coach teaches a split keyboard's layout by doing: it lights the key to press and confirms each action from the keyboard's own console.
It also times thumb-key presses from the keyboard's clock and ranks the thumb positions, so the next keyboard revision is chosen from measurements.
Evidence: [README.md](README.md).

## Naming

- Product/repo name: `keyfit-coach`
- Internal Python package: `keyfit_coach`
- CLI entrypoint: `keyfit-coach`

## Repo facts

- The firmware keymap, `firmware/matrix.json` and `layout/keys-*.json` are the one
  source of the layout; the page reads them at run time. Never copy keycodes or
  positions into the web code.
- `firmware/tools/gen_keymap.py` writes the keymap block and `firmware/matrix.json`;
  edit the generator, not its output.
- With VIA, the live keymap is on the keyboard and the Director's approved layout is
  `approved-layout.json` in the data folder. Propose key changes through `proposal.json` there;
  never write keys over VIA without the Director's confirmation in the page. When changing the
  firmware default keymap, fold the approved layout into `firmware/tools/gen_keymap.py` first.
- Practice results live outside the repo (`~/Library/Application Support/keyfit-coach`).
  The repository is public: never commit results, recordings, hand scans or
  anything about the Director's health.
- The camera turns on only when the Director presses Start camera. Never store or send video;
  posture numbers stay in the data folder with the other results.
- Flash only the USB (left) half, and only when the Director has put it in
  flashing mode or asked.
- Use `.github/github.json` for repo commands and quality gates.

## Tests

Follow the shared Tests rules in the global agent instructions
([`instructions/global.md`](https://github.com/cbusillo/codex-skills/blob/main/instructions/global.md#tests)).
Python follows the shared [Python style](https://github.com/cbusillo/codex-skills/blob/main/skills/references/python-odoo-style.md);
web code is plain ES modules with no build step, formatted with Prettier.
