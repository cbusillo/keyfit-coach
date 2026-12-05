import assert from "node:assert/strict";
import { test } from "node:test";

import { lensName, zoomText } from "../js/camera-panel.js";

test("Safari's camera names read as the lenses on the phone", () => {
    assert.deepEqual(
        [
            "Back Ultra Wide Camera",
            "Back Camera",
            "Back Telephoto Camera",
            "Back Triple Camera",
            "Back Dual Wide Camera",
        ].map(lensName),
        [
            "Ultra Wide 0.5×",
            "Wide 1×",
            "Telephoto",
            "Triple (0.5× and up)",
            "Dual Wide (0.5× and up)",
        ],
    );
});

test("zoom 1 on a camera that starts at the ultra-wide reads as 0.5× on the phone", () => {
    assert.equal(zoomText(1, "Back Triple Camera"), "1.0 (0.5× on the phone)");
    assert.equal(zoomText(2, "Back Camera"), "2.0 (2.0× on the phone)");
    assert.equal(zoomText(3, "Back Telephoto Camera"), "3.0");
});
