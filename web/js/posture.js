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

const NEAR_ARM_HAND_LENGTHS = 2;

function isNearAnArm(hand, pose) {
    const wrists = armsWithVisibleWrist(pose).map((arm) => pose[arm.wrist]);
    if (!wrists.length) {
        return true;
    }
    const reach = NEAR_ARM_HAND_LENGTHS * apparentSize(hand);
    return wrists.some(
        (wrist) => Math.hypot(wrist.x - hand[HAND.wrist].x, wrist.y - hand[HAND.wrist].y) <= reach,
    );
}

function labelHands(hands, pose, view, watching) {
    if (watching === "right" || watching === "left") {
        const biggest = hands.reduce((best, hand) =>
            apparentSize(hand) > apparentSize(best) ? hand : best,
        );
        return [[watching, biggest]];
    }
    const sides = handSides(hands, view === "top" ? "front" : view, pose);
    return hands.map((hand, index) => [sides[index], hand]);
}

function measureHand(result, index, pose, poseWorld, aspect) {
    const image = result.landmarks[index];
    const world = result.worldLandmarks[index];
    const arm = nearestArm(image, pose);
    return {
        thumb: thumbFlexion(world),
        spread: thumbSpread(image, aspect),
        wristSideways: sidewaysWristBend(pose, arm, image, aspect),
        wristUp: poseWorld ? (wristAngles(poseWorld, arm, world)?.extension ?? null) : null,
        ...imagePoints(image, aspect),
    };
}

/**
 * @param {TrackingResult} result
 * @param {?TrackingResult} poseResult
 * @param {number} aspect
 * @param {{ view: "front" | "top", watching: "right" | "left" | "both" }} options
 */
export function measureView(result, poseResult, aspect, { view, watching }) {
    const pose = poseResult?.landmarks.length ? poseResult.landmarks[0] : null;
    const poseWorld = poseResult?.worldLandmarks.length ? poseResult.worldLandmarks[0] : null;
    const real = result.landmarks
        .map((landmarks, index) => ({ landmarks, index }))
        .filter(({ landmarks }) => isNearAnArm(landmarks, pose))
        .slice(0, 2);
    if (!real.length) {
        return null;
    }
    const labelled = labelHands(
        real.map(({ landmarks }) => landmarks),
        pose,
        view,
        watching,
    );
    return Object.fromEntries(
        labelled.map(([side, landmarks]) => {
            const { index } = real.find((hand) => hand.landmarks === landmarks);
            return [side, measureHand(result, index, pose, poseWorld, aspect)];
        }),
    );
}
