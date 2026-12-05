import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import { BoardClock } from "../js/clock.js";
import { parseKeymap, resolveKey } from "../js/keymap.js";
import { buildLayout } from "../js/layout.js";
import { parseLine } from "../js/lines.js";
import { planTrials, planTrust, startKey } from "../js/thumb-test.js";

const repoFile = (path) => readFileSync(new URL(`../../${path}`, import.meta.url), "utf8");
const firmwareLayers = () => parseKeymap(repoFile("firmware/thumbfit/keymaps/thumbfit/keymap.c"));
const realLayout = () =>
    buildLayout(
        [
            JSON.parse(repoFile("layout/keys-left.json")),
            JSON.parse(repoFile("layout/keys-right.json")),
        ],
        JSON.parse(repoFile("firmware/matrix.json")),
    );

test("every layer the firmware declares is read as a full matrix", () => {
    const source = repoFile("firmware/thumbfit/keymaps/thumbfit/keymap.c");
    const declared = source.match(/enum layers \{([^}]*)}/)[1].split(",").length;
    const layers = firmwareLayers();
    assert.equal(layers.filter(Boolean).length, declared);
    const shape = (layer) => layer.grid.map((row) => row.length).join();
    assert.ok(layers.every((layer) => shape(layer) === shape(layers[0])));
});

test("a transparent key on a held layer types the key from the layer below", () => {
    const layers = [
        { name: "BASE", grid: [["KC_A", "KC_B"]] },
        { name: "NAV", grid: [["____", "KC_LEFT"]] },
    ];
    assert.equal(resolveKey(layers, 0b11, 0, 0).code, "KC_A");
    assert.equal(resolveKey(layers, 0b11, 0, 1).code, "KC_LEFT");
    assert.equal(resolveKey(layers, 0b01, 0, 1).code, "KC_B");
});

test("every wired matrix position is drawn exactly once", () => {
    const matrix = JSON.parse(repoFile("firmware/matrix.json"));
    const wired = Object.values(matrix).flatMap((half) => [
        ...half.fingerRows.flatMap((row) => half.fingerCols.map((col) => `${row},${col}`)),
        ...half.thumbs.map((thumb) => `${thumb.row},${thumb.col}`),
    ]);
    const drawn = realLayout().keys.map((key) => key.id);
    assert.deepEqual([...drawn].sort(), [...wired].sort());
});

test("every key the firmware maps on the base layer has a drawn key", () => {
    const drawn = new Set(realLayout().keys.map((key) => key.id));
    firmwareLayers()[0].grid.forEach((row, rowIndex) =>
        row.forEach(
            (code, colIndex) =>
                code !== "XXXX" &&
                assert.ok(drawn.has(`${rowIndex},${colIndex}`), `${code} is not drawn`),
        ),
    );
});

test("console lines become events with the board's time", () => {
    assert.deepEqual(parseLine("KEY 13 0 1 52311"), {
        type: "KEY",
        row: 13,
        col: 0,
        pressed: true,
        boardMs: 52311,
    });
    assert.deepEqual(parseLine("MOVE L -3 7 900"), {
        type: "MOVE",
        side: "left",
        x: -3,
        y: 7,
        boardMs: 900,
    });
    assert.equal(parseLine("garbage from an old build"), null);
});

test("the clock follows a board clock that runs slow instead of keeping a stale offset", () => {
    const clock = new BoardClock();
    clock.observe(1000, 0);
    clock.observe(61000, 59950);
    assert.equal(clock.boardTimeAt(61000), 59950);
});

test("the thumb test alternates hand blocks and asks each key equally often", () => {
    const keys = realLayout().keys.filter((key) => key.kind === "thumb");
    const plan = planTrials(keys, 4);
    const leftStart = startKey(keys, "left");
    for (const key of keys) {
        assert.equal(plan.filter((planned) => planned === key).length, key === leftStart ? 0 : 4);
    }
    const blockSides = [];
    for (const key of plan) {
        if (blockSides.at(-1) !== key.side) {
            blockSides.push(key.side);
        }
    }
    assert.deepEqual(blockSides, [
        "right",
        "left",
        "right",
        "left",
        "right",
        "left",
        "right",
        "left",
    ]);
    assert.ok(plan.every((key, index) => index === 0 || key !== plan[index - 1]));
});

test("the camera trust check is twenty presses of the same right thumb key", () => {
    const keys = realLayout().keys.filter((key) => key.kind === "thumb");
    const plan = planTrust(keys);
    assert.equal(plan.length, 20);
    assert.ok(plan.every((key) => key === startKey(keys, "right")));
});
