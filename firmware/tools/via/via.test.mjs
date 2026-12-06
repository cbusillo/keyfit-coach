import assert from "node:assert/strict";
import { test } from "node:test";

import { committedViaDefinition, viaDefinitionFromRepo } from "../gen_via.mjs";

test("firmware/via.json matches the keymap and layout it is generated from", () => {
    const asWritten = JSON.parse(JSON.stringify(viaDefinitionFromRepo()));
    assert.deepEqual(asWritten, committedViaDefinition());
});
