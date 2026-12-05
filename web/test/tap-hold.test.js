import assert from "node:assert/strict";
import { test } from "node:test";

import { TapHoldCounter } from "../js/tap-hold.js";

const SPACE_NAV = "LT(_NAV, KC_SPC)";
const BACKSPACE_SYM = "LT(_SYM, KC_BSPC)";

function counter() {
    const saved = [];
    return { counter: new TapHoldCounter({ save: (row) => saved.push(row), session: "s" }), saved };
}

test("holding Space for an arrow, then Backspace within a second, counts as a likely misfire", () => {
    const { counter: c, saved } = counter();
    c.onPress("5,6", SPACE_NAV, 0);
    c.onPress("10,2", "KC_LEFT", 100);
    c.onRelease("5,6", 150);
    c.onPress("13,0", BACKSPACE_SYM, 600);
    c.onRelease("13,0", 650);
    c.flush();
    const space = saved.find((row) => row.key === SPACE_NAV);
    assert.deepEqual([space.uses, space.holds, space.likelyMisfires], [1, 1, 1]);
});

test("a quick Space tap followed by Backspace is ordinary typing, not a misfire", () => {
    const { counter: c, saved } = counter();
    c.onPress("5,6", SPACE_NAV, 0);
    c.onRelease("5,6", 80);
    c.onPress("13,0", BACKSPACE_SYM, 300);
    c.onRelease("13,0", 350);
    c.flush();
    const space = saved.find((row) => row.key === SPACE_NAV);
    assert.deepEqual([space.uses, space.holds, space.likelyMisfires], [1, 0, 0]);
});

test("Backspace more than a second after a hold is not counted", () => {
    const { counter: c, saved } = counter();
    c.onPress("5,6", SPACE_NAV, 0);
    c.onRelease("5,6", 400);
    c.onPress("13,0", BACKSPACE_SYM, 1600);
    c.flush();
    assert.equal(saved.find((row) => row.key === SPACE_NAV).likelyMisfires, 0);
});
