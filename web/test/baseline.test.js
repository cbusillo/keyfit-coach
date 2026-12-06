import assert from "node:assert/strict";
import { test } from "node:test";

import { PASSAGES, isTypingKey, wordsPerMinute } from "../js/baseline.js";

test("a word is five characters, so 300 characters in a minute is 60 words a minute", () => {
    assert.equal(wordsPerMinute(300, 60000), 60);
});

test("only keys that type a character count; shortcuts and Shift alone do not", () => {
    assert.equal(isTypingKey({ key: "a", metaKey: false, ctrlKey: false, altKey: false }), true);
    assert.equal(
        isTypingKey({ key: "Shift", metaKey: false, ctrlKey: false, altKey: false }),
        false,
    );
    assert.equal(isTypingKey({ key: "c", metaKey: true, ctrlKey: false, altKey: false }), false);
});

test("every passage can be typed on a plain US keyboard", () => {
    for (const passage of PASSAGES) {
        assert.match(passage, /^[\x20-\x7e]+$/);
    }
});
