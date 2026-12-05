import assert from "node:assert/strict";
import { test } from "node:test";

import {
    HAND,
    POSE_ARMS,
    flexionAt,
    handSide,
    nearestArm,
    postureFrom,
    sidewaysWristBend,
    thumbFlexion,
    thumbSpread,
    wristAngles,
} from "../js/posture.js";

const POSE_RIGHT_ARM = POSE_ARMS.right;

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
    close(wristAngles(pose, POSE_RIGHT_ARM, hand).extension, 45);
    close(wristAngles(pose, POSE_RIGHT_ARM, hand).deviation, 0);
});

test("a hand turned sideways from the forearm reads as deviation, not extension", () => {
    const [pose, hand] = arm(point(1, 0, -1));
    close(wristAngles(pose, POSE_RIGHT_ARM, hand).extension, 0);
    close(Math.abs(wristAngles(pose, POSE_RIGHT_ARM, hand).deviation), 45);
});

test("wrist angles are not guessed when the elbow is out of view", () => {
    const [pose, hand] = arm(point(0, -1, -1));
    pose[POSE_RIGHT_ARM.elbow].visibility = 0.1;
    assert.equal(wristAngles(pose, POSE_RIGHT_ARM, hand), null);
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
    close(sidewaysWristBend(pose, POSE_RIGHT_ARM, hand, 1), 0);
    hand[HAND.middleMcp] = point(0.5, 0);
    close(sidewaysWristBend(pose, POSE_RIGHT_ARM, hand, 1), 45);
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

test("the tracker's mirror-image hand labels are flipped for an unmirrored camera", () => {
    assert.equal(handSide({ categoryName: "Left" }), "right");
    assert.equal(handSide({ categoryName: "Right" }), "left");
});

test("each hand is measured against the arm whose wrist is nearest to it in the picture", () => {
    const pose = [];
    pose[POSE_ARMS.left.wrist] = point(0.2, 0.5);
    pose[POSE_ARMS.right.wrist] = point(0.8, 0.5);
    const hand = [];
    hand[HAND.wrist] = point(0.75, 0.52);
    assert.equal(nearestArm(hand, pose), POSE_ARMS.right);
    hand[HAND.wrist] = point(0.25, 0.48);
    assert.equal(nearestArm(hand, pose), POSE_ARMS.left);
});

test("two tracked hands give separate left and right postures", () => {
    const straightHand = () => Array.from({ length: 21 }, (_, index) => point(index * 0.01, 0.5));
    const result = {
        landmarks: [straightHand(), straightHand()],
        worldLandmarks: [straightHand(), straightHand()],
        handedness: [
            [{ categoryName: "Left", score: 0.9 }],
            [{ categoryName: "Right", score: 0.9 }],
        ],
    };
    const posture = postureFrom(result, null, 1);
    assert.deepEqual(Object.keys(posture).sort(), ["left", "right"]);
    assert.equal(posture.right.wrist, null);
});
