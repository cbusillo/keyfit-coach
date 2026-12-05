import assert from "node:assert/strict";
import { test } from "node:test";

import { PostureRecorder } from "../js/posture-recorder.js";

const layout = { keys: [{ id: "13,0", kind: "thumb", side: "right", angle: 10 }] };
const hand = (tipY) => ({
    thumb: { cmc: 10, mcp: 20, ip: 30 },
    wrist: null,
    tip: [0.5, tipY],
    handLength: 0.2,
});
const posture = (tipY) => ({ right: hand(tipY), left: hand(tipY + 0.1) });

function recorderAt(offsetMs) {
    const saved = [];
    const recorder = new PostureRecorder({
        clock: { offset: () => offsetMs },
        layout,
        save: (sample) => saved.push(sample),
    });
    recorder.start("s1", "iPhone Camera");
    return { recorder, saved };
}

test("a key press is saved with the camera frame captured at the same moment", () => {
    const { recorder, saved } = recorderAt(1000);
    recorder.addFrame(1990, posture(0.4));
    recorder.addFrame(2030, posture(0.6));
    recorder.onKey({ row: 13, col: 0, pressed: true, boardMs: 1000 });
    recorder.addFrame(2060, posture(0.7));
    assert.equal(saved.length, 1);
    assert.deepEqual([saved[0].tip[1], saved[0].angle, saved[0].keyKind], [0.4, 10, "thumb"]);
});

test("a left-half key is saved with the left hand, and skipped when only the right hand is seen", () => {
    const { recorder, saved } = recorderAt(0);
    recorder.addFrame(100, posture(0.5));
    recorder.onKey({ row: 3, col: 2, pressed: true, boardMs: 100 });
    recorder.addFrame(200, { right: hand(0.5) });
    recorder.onKey({ row: 3, col: 2, pressed: true, boardMs: 200 });
    assert.equal(saved.length, 1);
    assert.deepEqual([saved[0].hand, saved[0].tip[1]], ["left", 0.6]);
});

test("ball rolls are sampled at most twice a second", () => {
    const { recorder, saved } = recorderAt(0);
    for (let ms = 0; ms <= 900; ms += 50) {
        recorder.addFrame(ms, posture(0.5));
        recorder.onMove({ side: "right", boardMs: ms });
    }
    assert.equal(saved.length, 2);
});

test("each saved sample records the lens and zoom of the frame it came from", () => {
    const { recorder, saved } = recorderAt(1000);
    recorder.addFrame(2000, posture(0.4), { lens: "Back Ultra Wide Camera", zoom: 1.3 });
    recorder.onKey({ row: 13, col: 0, pressed: true, boardMs: 1000 });
    assert.deepEqual([saved[0].lens, saved[0].zoom], ["Back Ultra Wide Camera", 1.3]);
});
