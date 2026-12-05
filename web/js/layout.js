const BALL_X = 48;
const BALL_RADIUS = 17;
const COLUMN_GAP_MM = 8;

export function buildLayout(halves, matrix) {
    const keys = [];
    const balls = [];
    for (const half of halves) {
        const wiring = matrix[half.side];
        const ball = half.keys.find((key) => key.ball);
        const shift = (half.side === "left" ? -BALL_X : BALL_X) - ball.center[0];
        const place = ([x, y]) => [x + shift, y];
        balls.push({ side: half.side, center: place(ball.center), radius: BALL_RADIUS });
        keys.push(
            ...fingerKeys(half, ball, wiring, place),
            ...thumbKeys(half, ball, wiring, place),
        );
    }
    checkEveryMatrixPositionOnce(keys);
    return { keys, balls };
}

function inwardDistance(side, ball, key) {
    return side === "left" ? ball.center[0] - key.center[0] : key.center[0] - ball.center[0];
}

function fingerKeys(half, ball, wiring, place) {
    const fingers = half.keys
        .filter((key) => key.cluster === "fingers")
        .map((key) => ({ key, inward: inwardDistance(half.side, ball, key) }))
        .sort((a, b) => a.inward - b.inward);
    let column = 0;
    return fingers.map(({ key, inward }, index) => {
        if (index > 0 && inward - fingers[index - 1].inward > COLUMN_GAP_MM) {
            column += 1;
        }
        return describeKey(
            half.side,
            wiring.fingerRows[key.designRow - 1],
            wiring.fingerCols[column],
            key,
            place,
            {
                kind: "finger",
            },
        );
    });
}

function thumbKeys(half, ball, wiring, place) {
    return half.keys
        .filter((key) => key.cluster === "thumbs" && !key.ball)
        .map((key) => {
            const dx = key.center[0] - ball.center[0];
            const dy = key.center[1] - ball.center[1];
            const drawnAngle = (Math.atan2(dy, dx) * 180) / Math.PI;
            const angle = normalizeDegrees(half.side === "right" ? drawnAngle : 180 - drawnAngle);
            const thumb = nearestThumb(wiring.thumbs, angle);
            return describeKey(half.side, thumb.row, thumb.col, key, place, {
                kind: "thumb",
                angle: thumb.angle,
                distanceMm: Math.round(Math.hypot(dx, dy)),
            });
        });
}

function describeKey(side, row, col, key, place, extra) {
    return {
        id: `${row},${col}`,
        side,
        row,
        col,
        center: place(key.center),
        points: key.corners.map(place),
        ...extra,
    };
}

function normalizeDegrees(degrees) {
    return ((degrees % 360) + 360) % 360;
}

function angleBetween(a, b) {
    const difference = Math.abs(a - b) % 360;
    return Math.min(difference, 360 - difference);
}

function nearestThumb(thumbs, angle) {
    return thumbs.reduce((best, thumb) =>
        angleBetween(thumb.angle, angle) < angleBetween(best.angle, angle) ? thumb : best,
    );
}

function checkEveryMatrixPositionOnce(keys) {
    const ids = new Set(keys.map((key) => key.id));
    if (ids.size !== keys.length) {
        throw new Error(
            "Two drawn keys map to the same matrix position; check firmware/matrix.json against the layout",
        );
    }
}
