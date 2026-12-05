import assert from "node:assert/strict";
import { test } from "node:test";

import { lensName } from "../js/camera-panel.js";

test("Safari's camera names read as the lenses on the phone", () => {
    assert.deepEqual(
        [
            "Back Ultra Wide Camera",
            "Back Camera",
            "Back Telephoto Camera",
            "Back Triple Camera",
        ].map(lensName),
        ["Ultra Wide 0.5×", "Wide 1×", "Telephoto", "Back Triple Camera"],
    );
});
