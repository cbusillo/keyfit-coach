const SIDES = ["right", "left"];

function names(sides) {
    return sides.join(" and ");
}

export function trackingStatus(status, nextStep) {
    if (!status.hands.length) {
        return { text: `No hand found. ${nextStep}`, kind: "warn" };
    }
    const found = `Found the ${names(status.hands)} hand${status.hands.length > 1 ? "s" : ""}`;
    if (!status.elbows.length) {
        return {
            text: `${found}; no elbow in view, so no wrist angles. ${nextStep}`,
            kind: "warn",
        };
    }
    return {
        text: `${found}, with the ${names(status.elbows)} elbow${status.elbows.length > 1 ? "s" : ""}.`,
        kind: "good",
    };
}

export function perHandReadout(posture, describe) {
    return SIDES.filter((side) => posture?.[side])
        .map(
            (side) => `${side.charAt(0).toUpperCase()}${side.slice(1)}: ${describe(posture[side])}`,
        )
        .join(" ");
}
