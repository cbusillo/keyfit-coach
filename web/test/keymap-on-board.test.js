import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import { Keycodes, parseCustomKeycodes } from "../js/keycodes.js";
import { LABELED_CODES, parseKeymap, parseLayerNames } from "../js/keymap.js";
import { buildLayout } from "../js/layout.js";
import { applyChanges, layersFromBoard, layoutChanges } from "../js/layouts.js";
import { buildViaDefinition } from "../js/via-definition.js";
import { keymapFromBytes } from "../js/via.js";

const repoFile = (path) => readFileSync(new URL(`../../${path}`, import.meta.url), "utf8");
const keymapSource = repoFile("firmware/thumbfit/keymaps/thumbfit/keymap.c");
const firmwareLayers = parseKeymap(keymapSource);
const keycodes = () =>
    new Keycodes(
        JSON.parse(repoFile("firmware/keycodes.json")),
        parseLayerNames(keymapSource),
        parseCustomKeycodes(keymapSource),
        new Set([...LABELED_CODES, ...firmwareLayers.flatMap((layer) => layer.grid.flat())]),
    );

test("every key in the firmware keymap reads back from the board under the same name", () => {
    const table = keycodes();
    for (const code of new Set(firmwareLayers.flatMap((layer) => layer.grid.flat()))) {
        assert.equal(table.nameFor(table.numberFor(code)), code);
    }
});

test("the board's keymap buffer is read layer by layer, high byte first", () => {
    const bytes = Uint8Array.from([0x00, 0x04, 0x52, 0x21, 0x00, 0x2c, 0x00, 0x01]);
    assert.deepEqual(keymapFromBytes(bytes, 2, 1, 2), [[[0x0004, 0x5221]], [[0x002c, 0x0001]]]);
});

test("a firmware keymap read from the board matches the firmware file", () => {
    const table = keycodes();
    const values = firmwareLayers.map((layer) =>
        layer.grid.map((row) => row.map((code) => table.numberFor(code))),
    );
    assert.deepEqual(
        layoutChanges(firmwareLayers, layersFromBoard(values, table, firmwareLayers)),
        [],
    );
});

test("applying a proposal's changes leaves exactly those keys different", () => {
    const changes = [{ layer: 0, row: 13, col: 5, code: "KC_SPC" }];
    assert.deepEqual(layoutChanges(firmwareLayers, applyChanges(firmwareLayers, changes)), changes);
});

test("usevia.app gets every drawn key once and a name for every custom keycode", () => {
    const layout = buildLayout(
        [
            JSON.parse(repoFile("layout/keys-left.json")),
            JSON.parse(repoFile("layout/keys-right.json")),
        ],
        JSON.parse(repoFile("firmware/matrix.json")),
    );
    const definition = buildViaDefinition(layout, parseCustomKeycodes(keymapSource), {
        rows: 14,
        cols: 7,
    });
    const labels = definition.layouts.keymap.map((row) => row[1]);
    assert.deepEqual([...labels].sort(), layout.keys.map((key) => key.id).sort());
    assert.equal(definition.customKeycodes.length, parseCustomKeycodes(keymapSource).length);
});

test("a layer-tap key reads back from the board as the same layer and key", () => {
    const table = keycodes();
    assert.equal(table.numberFor("LT(_NAV, KC_SPC)"), 0x412c);
    assert.equal(table.nameFor(0x412c), "LT(_NAV, KC_SPC)");
});
