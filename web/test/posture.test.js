import assert from "node:assert/strict";
import { test } from "node:test";

import {
    HAND,
    POSE_RIGHT_ARM,
    flexionAt,
    sidewaysWristBend,
    thumbFlexion,
    thumbSpread,
    wristAngles,
} from "../js/posture.js";

const point = (x, y, z = 0) => ({ x, y, z });
const close = (actual, expected) =>
    assert.ok(Math.abs(actual - expected) < 0.5, `${actual} is not ${expected}`);

test("a straight joint has no flexion and a right-angle joint has 90 degrees", () => {
    close(flexionAt(point(0, 0), point(1, 0), point(2, 0)), 0);
    close(flexionAt(point(0, 0), point(1, 0), point(1, 1)), 90);
});

test("thumb flexion is read at the base, middle and last joints", () => {
    const hand = [];
    hand[HAND.wrist] = point(0, 0);
    hand[HAND.thumbCmc] = point(1, 0);
    hand[HAND.thumbMcp] = point(2, 0);
    hand[HAND.thumbIp] = point(3, 0);
    hand[HAND.thumbTip] = point(3, 1);
    const flexion = thumbFlexion(hand);
    close(flexion.cmc, 0);
    close(flexion.mcp, 0);
    close(flexion.ip, 90);
});

function arm(handDirection) {
    const pose = [];
    pose[POSE_RIGHT_ARM.elbow] = { ...point(0, 0, 0), visibility: 1 };
    pose[POSE_RIGHT_ARM.wrist] = { ...point(0, 0, -1), visibility: 1 };
    const hand = [];
    hand[HAND.wrist] = point(0, 0, 0);
    hand[HAND.middleMcp] = handDirection;
    return [pose, hand];
}

test("a hand bent up from a level forearm reads as wrist extension", () => {
    const [pose, hand] = arm(point(0, -1, -1));
    close(wristAngles(pose, hand).extension, 45);
    close(wristAngles(pose, hand).deviation, 0);
});

test("a hand turned sideways from the forearm reads as deviation, not extension", () => {
    const [pose, hand] = arm(point(1, 0, -1));
    close(wristAngles(pose, hand).extension, 0);
    close(Math.abs(wristAngles(pose, hand).deviation), 45);
});

test("wrist angles are not guessed when the elbow is out of view", () => {
    const [pose, hand] = arm(point(0, -1, -1));
    pose[POSE_RIGHT_ARM.elbow].visibility = 0.1;
    assert.equal(wristAngles(pose, hand), null);
});

test("from above, the thumb's spread is the angle between its base bone and the index bone", () => {
    const hand = [];
    hand[HAND.wrist] = point(0, 0);
    hand[HAND.thumbCmc] = point(0, 0);
    hand[HAND.thumbMcp] = point(1, -1);
    hand[HAND.indexMcp] = point(0, -1);
    close(thumbSpread(hand, 1), 45);
});

test("from above, a hand in line with the forearm has no sideways bend", () => {
    const pose = [];
    pose[POSE_RIGHT_ARM.elbow] = { ...point(0, 1), visibility: 1 };
    pose[POSE_RIGHT_ARM.wrist] = { ...point(0, 0.5), visibility: 1 };
    const hand = [];
    hand[HAND.wrist] = point(0, 0.5);
    hand[HAND.middleMcp] = point(0, 0);
    close(sidewaysWristBend(pose, hand, 1), 0);
    hand[HAND.middleMcp] = point(0.5, 0);
    close(sidewaysWristBend(pose, hand, 1), 45);
});

test("the iPad uses its plain back camera, not the ultra-wide or the front", async () => {
    const { preferredCamera } = await import("../js/camera.js");
    const cameras = [
        { deviceId: "f", label: "Front Camera" },
        { deviceId: "u", label: "Back Ultra Wide Camera" },
        { deviceId: "b", label: "Back Camera" },
    ];
    assert.equal(preferredCamera(cameras, "front").deviceId, "b");
    assert.equal(
        preferredCamera(
            [
                { deviceId: "m", label: "FaceTime HD Camera" },
                { deviceId: "i", label: "iPhone Camera" },
            ],
            "side",
        ).deviceId,
        "i",
    );
});
