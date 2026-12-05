const FRAME_HISTORY_MS = 2000;
const MAX_FRAME_GAP_MS = 80;
const BALL_SAMPLE_EVERY_MS = 500;
const FIRST_RIGHT_HALF_ROW = 7;
const DECIMALS = 10000;

function rounded(value) {
    if (typeof value === "number") {
        return Math.round(value * DECIMALS) / DECIMALS;
    }
    if (Array.isArray(value)) {
        return value.map(rounded);
    }
    if (value && typeof value === "object") {
        return Object.fromEntries(
            Object.entries(value).map(([name, inner]) => [name, rounded(inner)]),
        );
    }
    return value;
}

export class PostureRecorder {
    constructor({ clock, layout, save, view, frameWaitMs }) {
        Object.assign(this, { clock, layout, save, view, frameWaitMs });
        this.frames = [];
        this.waiting = [];
        this.session = null;
        this.lastBallSampleMs = -Infinity;
    }

    start(session, camera) {
        this.session = session;
        this.camera = camera;
        this.frames = [];
        this.waiting = [];
    }

    stop() {
        this.session = null;
    }

    addFrame(captureMs, posture, setup = null) {
        this.frames.push({ captureMs, posture, setup });
        while (this.frames[0].captureMs < captureMs - FRAME_HISTORY_MS) {
            this.frames.shift();
        }
        this.settleWaiting(captureMs);
    }

    onKey(event) {
        if (!this.session || !event.pressed) {
            return;
        }
        const key = this.layout.keys.find(
            (candidate) => candidate.id === `${event.row},${event.col}`,
        );
        const side = key?.side ?? (event.row < FIRST_RIGHT_HALF_ROW ? "left" : "right");
        this.waitForFrame(event.boardMs, side, {
            source: "key",
            row: event.row,
            col: event.col,
            keyKind: key?.kind ?? null,
            side,
            angle: key?.angle ?? null,
        });
    }

    onMove(event) {
        if (!this.session || event.side !== "right") {
            return;
        }
        const pageMs = this.pageTime(event.boardMs);
        if (pageMs - this.lastBallSampleMs < BALL_SAMPLE_EVERY_MS) {
            return;
        }
        this.lastBallSampleMs = pageMs;
        this.waitForFrame(event.boardMs, "right", { source: "ball", side: "right" });
    }

    pageTime(boardMs) {
        return boardMs + this.clock.offset();
    }

    waitForFrame(boardMs, hand, details) {
        this.waiting.push({ pageMs: this.pageTime(boardMs), hand, details });
        this.settleWaiting(this.frames.at(-1)?.captureMs ?? -Infinity);
    }

    settleWaiting(latestCaptureMs) {
        this.waiting = this.waiting.filter((pending) => {
            if (
                latestCaptureMs < pending.pageMs &&
                performance.now() - pending.pageMs < this.frameWaitMs
            ) {
                return true;
            }
            this.recordNearest(pending);
            return false;
        });
    }

    recordNearest({ pageMs, hand, details }) {
        const nearest = this.frames.reduce(
            (best, frame) =>
                !best || Math.abs(frame.captureMs - pageMs) < Math.abs(best.captureMs - pageMs)
                    ? frame
                    : best,
            null,
        );
        const gapMs = nearest ? Math.abs(nearest.captureMs - pageMs) : Infinity;
        const handPosture = nearest?.posture?.[hand];
        if (!handPosture || gapMs > MAX_FRAME_GAP_MS) {
            return;
        }
        this.save({
            kind: "posture",
            view: this.view,
            session: this.session,
            at: new Date().toISOString(),
            camera: this.camera,
            lens: nearest.setup?.lens ?? null,
            zoom: nearest.setup?.zoom ?? null,
            frameGapMs: Math.round(gapMs),
            eventPageMs: Math.round(pageMs),
            hand,
            ...rounded(handPosture),
            ...details,
        });
    }
}
