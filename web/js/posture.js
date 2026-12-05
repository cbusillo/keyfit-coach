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
export const POSE_RIGHT_ARM = { shoulder: 12, elbow: 14, wrist: 16 };
const MIN_VISIBILITY = 0.5;

function vector(from, to) {
    return { x: to.x - from.x, y: to.y - from.y, z: to.z - from.z };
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

export function wristAngles(poseWorld, handWorld) {
    const elbow = poseWorld[POSE_RIGHT_ARM.elbow];
    const wrist = poseWorld[POSE_RIGHT_ARM.wrist];
    if (
        !elbow ||
        !wrist ||
        Math.min(elbow.visibility ?? 1, wrist.visibility ?? 1) < MIN_VISIBILITY
    ) {
        return null;
    }
    const forearm = vector(elbow, wrist);
    const hand = vector(handWorld[HAND.wrist], handWorld[HAND.middleMcp]);
    return {
        extension: pitch(hand) - pitch(forearm),
        deviation: ((heading(hand) - heading(forearm) + 540) % 360) - 180,
    };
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

/**
 * @param {?TrackingResult} pose
 * @returns {?any[]}
 */
function armWorld(pose) {
    return pose && pose.worldLandmarks.length ? pose.worldLandmarks[0] : null;
}

/** @typedef {{ landmarks: any[][], worldLandmarks: any[][] }} TrackingResult */

/**
 * @param {TrackingResult} result
 * @param {?TrackingResult} pose
 * @param {number} aspect
 */
export function postureFrom(result, pose, aspect) {
    if (!result.landmarks.length) {
        return null;
    }
    const handWorld = result.worldLandmarks[0];
    return {
        thumb: thumbFlexion(handWorld),
        wrist: armWorld(pose) ? wristAngles(armWorld(pose), handWorld) : null,
        ...imagePoints(result.landmarks[0], aspect),
    };
}

function flatVector(from, to, aspect) {
    return { x: (to.x - from.x) * aspect, y: to.y - from.y, z: 0 };
}

export function thumbSpread(landmarks, aspect) {
    return angleBetween(
        flatVector(landmarks[HAND.thumbCmc], landmarks[HAND.thumbMcp], aspect),
        flatVector(landmarks[HAND.wrist], landmarks[HAND.indexMcp], aspect),
    );
}

export function sidewaysWristBend(poseLandmarks, handLandmarks, aspect) {
    const elbow = poseLandmarks?.[POSE_RIGHT_ARM.elbow];
    const wrist = poseLandmarks?.[POSE_RIGHT_ARM.wrist];
    if (
        !elbow ||
        !wrist ||
        Math.min(elbow.visibility ?? 1, wrist.visibility ?? 1) < MIN_VISIBILITY
    ) {
        return null;
    }
    return angleBetween(
        flatVector(elbow, wrist, aspect),
        flatVector(handLandmarks[HAND.wrist], handLandmarks[HAND.middleMcp], aspect),
    );
}

/**
 * @param {TrackingResult} result
 * @param {?TrackingResult} pose
 * @param {number} aspect
 */
export function topViewFrom(result, pose, aspect) {
    if (!result.landmarks.length) {
        return null;
    }
    const hand = result.landmarks[0];
    return {
        thumbSpread: thumbSpread(hand, aspect),
        wristSideways: sidewaysWristBend(pose?.landmarks[0] ?? null, hand, aspect),
    };
}
