import assert from "node:assert/strict";
import { test } from "node:test";

import { LESSON_ITEMS, Scheduler, TARGET_MS, judgeKeyPress, judgeScroll } from "../js/lessons.js";

test("a capital without Shift held counts as a mistake", () => {
    assert.equal(judgeKeyPress({ code: "KC_A", shift: true }, "KC_A", false), "wrong");
    assert.equal(judgeKeyPress({ code: "KC_A", shift: true }, "KC_A", true), "right");
});

test("pressing Shift or a layer key on the way to the target is not a mistake", () => {
    assert.equal(judgeKeyPress({ code: "KC_LEFT" }, "MO(_NAV)", false), "neutral");
    assert.equal(judgeKeyPress({ code: "KC_A", shift: true }, "KC_LSFT", false), "neutral");
    assert.equal(judgeKeyPress({ code: "KC_SPC" }, "KC_ENT", false), "wrong");
});

test("scrolling counts once it moves far enough in the asked direction", () => {
    assert.equal(judgeScroll({ scroll: 1 }, 1), "neutral");
    assert.equal(judgeScroll({ scroll: 1 }, 3), "right");
    assert.equal(judgeScroll({ scroll: 1 }, -3), "wrong");
});

const quick = () => Array.from({ length: 5 }, () => [TARGET_MS / 2, 0]);

test("the next action is added once the current ones are quick and accurate", () => {
    const scheduler = new Scheduler(LESSON_ITEMS);
    const before = scheduler.unlocked;
    for (const item of LESSON_ITEMS.slice(0, before)) {
        for (const [ms, errors] of quick()) {
            scheduler.record(item.id, ms, errors);
        }
    }
    assert.equal(scheduler.unlocked, before + 1);
});

test("a slow, error-prone action comes up more often than a mastered one", () => {
    const scheduler = new Scheduler(LESSON_ITEMS, {
        space: quick(),
        enter: Array.from({ length: 5 }, () => [TARGET_MS * 2, 1]),
    });
    assert.ok(scheduler.weight("enter") > 3 * scheduler.weight("space"));
});

test("tapping a hold-Space key counts as Space, and holding it on the way to an arrow is no mistake", () => {
    assert.equal(judgeKeyPress({ code: "KC_SPC" }, "LT(_NAV, KC_SPC)", false), "right");
    assert.equal(judgeKeyPress({ code: "KC_LEFT" }, "LT(_NAV, KC_SPC)", false), "neutral");
});
