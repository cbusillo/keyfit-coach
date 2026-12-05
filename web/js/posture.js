const DEGREES_PER_RADIAN = 180 / Math.PI;
export const HAND = {
    wrist: 0,
    thumbCmc: 1,
    thumbMcp: 2,
    thumbIp: 3,
    thumbTip: 4,
    indexMcp: 5,
    middleMcp: 9,
};
export const POSE_ARMS = {
    left: { shoulder: 11, elbow: 13, wrist: 15 },
    right: { shoulder: 12, elbow: 14, wrist: 16 },
};
const MIN_VISIBILITY = 0.5;
const MIN_ARM_VISIBILITY = 0.3;

/** @typedef {{ landmarks: any[][], worldLandmarks: any[][], handedness?: any[][] }} TrackingResult */
/** @typedef {{ shoulder: number, elbow: number, wrist: number }} Arm */

function vector(from, to) {
    return { x: to.x - from.x, y: to.y - from.y, z: to.z - from.z };
}

function flatVector(from, to, aspect) {
    return { x: (to.x - from.x) * aspect, y: to.y - from.y, z: 0 };
}

function length(v) {
    return Math.hypot(v.x, v.y, v.z);
}

export function angleBetween(u, v) {
    const cosine = (u.x * v.x + u.y * v.y + u.z * v.z) / (length(u) * length(v));
    return Math.acos(Math.min(1, Math.max(-1, cosine))) * DEGREES_PER_RADIAN;
}

export function flexionAt(before, joint, after) {
    return angleBetween(vector(before, joint), vector(joint, after));
}

export function thumbFlexion(world) {
    return {
        cmc: flexionAt(world[HAND.wrist], world[HAND.thumbCmc], world[HAND.thumbMcp]),
        mcp: flexionAt(world[HAND.thumbCmc], world[HAND.thumbMcp], world[HAND.thumbIp]),
        ip: flexionAt(world[HAND.thumbMcp], world[HAND.thumbIp], world[HAND.thumbTip]),
    };
}

function pitch(v) {
    return Math.atan2(-v.y, Math.hypot(v.x, v.z)) * DEGREES_PER_RADIAN;
}

function heading(v) {
    return Math.atan2(v.x, -v.z) * DEGREES_PER_RADIAN;
}

function visibleArm(pose, arm) {
    const elbow = pose?.[arm.elbow];
    const wrist = pose?.[arm.wrist];
    if (
        !elbow ||
        !wrist ||
        Math.min(elbow.visibility ?? 1, wrist.visibility ?? 1) < MIN_VISIBILITY
    ) {
        return null;
    }
    return { elbow, wrist };
}

export function wristAngles(poseWorld, arm, handWorld) {
    const visible = visibleArm(poseWorld, arm);
    if (!visible) {
        return null;
    }
    const forearm = vector(visible.elbow, visible.wrist);
    const hand = vector(handWorld[HAND.wrist], handWorld[HAND.middleMcp]);
    return {
        extension: pitch(hand) - pitch(forearm),
        deviation: ((heading(hand) - heading(forearm) + 540) % 360) - 180,
    };
}

export function thumbSpread(landmarks, aspect) {
    return angleBetween(
        flatVector(landmarks[HAND.thumbCmc], landmarks[HAND.thumbMcp], aspect),
        flatVector(landmarks[HAND.wrist], landmarks[HAND.indexMcp], aspect),
    );
}

export function sidewaysWristBend(poseLandmarks, arm, handLandmarks, aspect) {
    const visible = visibleArm(poseLandmarks, arm);
    if (!visible) {
        return null;
    }
    return angleBetween(
        flatVector(visible.elbow, visible.wrist, aspect),
        flatVector(handLandmarks[HAND.wrist], handLandmarks[HAND.middleMcp], aspect),
    );
}

export function imagePoints(landmarks, aspect) {
    const point = (index) => [landmarks[index].x * aspect, landmarks[index].y];
    const [wristX, wristY] = point(HAND.wrist);
    const [middleX, middleY] = point(HAND.middleMcp);
    return {
        tip: point(HAND.thumbTip),
        handLength: Math.hypot(middleX - wristX, middleY - wristY),
    };
}

function apparentSize(landmarks) {
    const wrist = landmarks[HAND.wrist];
    const knuckle = landmarks[HAND.middleMcp];
    return Math.hypot(knuckle.x - wrist.x, knuckle.y - wrist.y);
}

function sidesByPosition(hands, view) {
    if (view === "front") {
        if (hands.length === 1) {
            return [hands[0][HAND.wrist].x < 0.5 ? "right" : "left"];
        }
        const furtherLeft = hands[0][HAND.wrist].x < hands[1][HAND.wrist].x ? 0 : 1;
        return hands.map((_, index) => (index === furtherLeft ? "right" : "left"));
    }
    if (hands.length === 1) {
        return ["right"];
    }
    const nearer = apparentSize(hands[0]) >= apparentSize(hands[1]) ? 0 : 1;
    return hands.map((_, index) => (index === nearer ? "right" : "left"));
}

const isVisible = (landmark) =>
    Boolean(landmark) && (landmark.visibility ?? 1) >= MIN_ARM_VISIBILITY;

function armsWithVisibleWrist(pose) {
    return Object.values(POSE_ARMS).filter((arm) => isVisible(pose?.[arm.wrist]));
}

function sideOfArmFacingCamera(arm, pose) {
    const other = arm === POSE_ARMS.left ? POSE_ARMS.right : POSE_ARMS.left;
    return pose[arm.shoulder].x < pose[other.shoulder].x ? "right" : "left";
}

function sidesByBody(hands, pose) {
    const bothShoulders =
        isVisible(pose?.[POSE_ARMS.left.shoulder]) && isVisible(pose?.[POSE_ARMS.right.shoulder]);
    if (!bothShoulders || !armsWithVisibleWrist(pose).length) {
        return null;
    }
    const sides = hands.map((hand) => sideOfArmFacingCamera(nearestArm(hand, pose), pose));
    if (sides.length === 2 && sides[0] === sides[1]) {
        return null;
    }
    return sides;
}

export function handSides(hands, view, pose = null) {
    return (view === "front" && sidesByBody(hands, pose)) || sidesByPosition(hands, view);
}

export function nearestArm(handLandmarks, poseLandmarks) {
    const arms = poseLandmarks ? armsWithVisibleWrist(poseLandmarks) : [];
    if (!arms.length) {
        return POSE_ARMS.right;
    }
    const distance = (arm) =>
        Math.hypot(
            poseLandmarks[arm.wrist].x - handLandmarks[HAND.wrist].x,
            poseLandmarks[arm.wrist].y - handLandmarks[HAND.wrist].y,
        );
    return arms.reduce((best, arm) => (distance(arm) < distance(best) ? arm : best));
}

/**
 * @param {TrackingResult} result
 * @param {?TrackingResult} pose
 * @param {"front" | "side"} view
 * @param {(index: number, arm: Arm, poseImage: ?any[], poseWorld: ?any[]) => object} measure
 */
function eachHand(result, pose, view, measure) {
    const poseImage = pose?.landmarks.length ? pose.landmarks[0] : null;
    const poseWorld = pose?.worldLandmarks.length ? pose.worldLandmarks[0] : null;
    const hands = result.landmarks.slice(0, 2);
    const sides = handSides(hands, view, poseImage);
    const measured = Object.fromEntries(
        hands.map((landmarks, index) => [
            sides[index],
            measure(index, nearestArm(landmarks, poseImage), poseImage, poseWorld),
        ]),
    );
    return hands.length ? measured : null;
}

/**
 * @param {TrackingResult} result
 * @param {?TrackingResult} pose
 * @param {number} aspect
 */
export function postureFrom(result, pose, aspect) {
    return eachHand(result, pose, "side", (index, arm, poseImage, poseWorld) => ({
        thumb: thumbFlexion(result.worldLandmarks[index]),
        wrist: poseWorld ? wristAngles(poseWorld, arm, result.worldLandmarks[index]) : null,
        ...imagePoints(result.landmarks[index], aspect),
    }));
}

/**
 * @param {TrackingResult} result
 * @param {?TrackingResult} pose
 * @param {number} aspect
 */
export function topViewFrom(result, pose, aspect) {
    return eachHand(result, pose, "front", (index, arm, poseImage) => ({
        thumbSpread: thumbSpread(result.landmarks[index], aspect),
        wristSideways: sidewaysWristBend(poseImage, arm, result.landmarks[index], aspect),
    }));
}
