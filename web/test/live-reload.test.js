import assert from "node:assert/strict";
import { test } from "node:test";

import { reloadDecision } from "../js/live-reload.js";

const loaded = { version: "a", boot: "1", restartPending: false };

test("an idle page reloads when a web file or the server changed", () => {
    assert.equal(reloadDecision(loaded, { ...loaded, version: "b" }, false), "reload");
    assert.equal(reloadDecision(loaded, { ...loaded, boot: "2" }, false), "reload");
});

test("a page with a camera, lesson or thumb test running waits instead of reloading", () => {
    assert.equal(reloadDecision(loaded, { ...loaded, version: "b" }, true), "wait");
    assert.equal(reloadDecision(loaded, { ...loaded, restartPending: true }, true), "wait");
});

test("nothing happens while nothing changed", () => {
    assert.equal(reloadDecision(loaded, loaded, false), "none");
});
