import assert from "node:assert/strict";
import { test } from "node:test";

import { ServerClock } from "../js/server-clock.js";

test("the clock offset comes from the quickest round trip, so a slow reply does not skew it", async () => {
    const trueOffset = 5000;
    let call = 0;
    const clock = new ServerClock(async () => {
        call += 1;
        const delayMs = call === 1 ? 40 : 2;
        const answeredAt = performance.now() + delayMs / 2;
        await new Promise((resolve) => setTimeout(resolve, delayMs));
        return answeredAt + trueOffset;
    });
    await clock.sync();
    assert.ok(Math.abs(clock.offset - trueOffset) < 5, `offset ${clock.offset}`);
    assert.ok(Math.abs(clock.pageTimeAt(clock.serverTimeAt(1234)) - 1234) < 1e-9);
});
