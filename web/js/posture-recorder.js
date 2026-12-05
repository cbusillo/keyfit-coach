const FRAME_HISTORY_MS = 2000;
const MAX_FRAME_GAP_MS = 80;
const GIVE_UP_AFTER_MS = 500;
const BALL_SAMPLE_EVERY_MS = 500;
const FIRST_RIGHT_HALF_ROW = 7;
const DECIMALS = 10;

const rounded = (value) => (value === null ? null : Math.round(value * DECIMALS) / DECIMALS);
const roundedAll = (values) =>
    values
        ? Object.fromEntries(Object.entries(values).map(([name, value]) => [name, rounded(value)]))
        : null;

export class PostureRecorder {
    constructor({ clock, layout, save }) {
        Object.assign(this, { clock, layout, save });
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

    addFrame(captureMs, posture) {
        this.frames.push({ captureMs, posture });
        while (this.frames[0].captureMs < captureMs - FRAME_HISTORY_MS) {
            this.frames.shift();
        }
        this.settleWaiting(captureMs);
    }

    onKey(event) {
        if (!this.session || !event.pressed || event.row < FIRST_RIGHT_HALF_ROW) {
            return;
        }
        const key = this.layout.keys.find(
            (candidate) => candidate.id === `${event.row},${event.col}`,
        );
        this.waitForFrame(event.boardMs, {
            source: "key",
            row: event.row,
            col: event.col,
            keyKind: key?.kind ?? null,
            side: key?.side ?? null,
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
        this.waitForFrame(event.boardMs, { source: "ball" });
    }

    pageTime(boardMs) {
        return boardMs + this.clock.offset();
    }

    waitForFrame(boardMs, details) {
        this.waiting.push({ pageMs: this.pageTime(boardMs), details });
        this.settleWaiting(this.frames.at(-1)?.captureMs ?? -Infinity);
    }

    settleWaiting(latestCaptureMs) {
        this.waiting = this.waiting.filter((pending) => {
            if (
                latestCaptureMs < pending.pageMs &&
                performance.now() - pending.pageMs < GIVE_UP_AFTER_MS
            ) {
                return true;
            }
            this.recordNearest(pending);
            return false;
        });
    }

    recordNearest({ pageMs, details }) {
        const nearest = this.frames.reduce(
            (best, frame) =>
                !best || Math.abs(frame.captureMs - pageMs) < Math.abs(best.captureMs - pageMs)
                    ? frame
                    : best,
            null,
        );
        const gapMs = nearest ? Math.abs(nearest.captureMs - pageMs) : Infinity;
        if (!nearest?.posture || gapMs > MAX_FRAME_GAP_MS) {
            return;
        }
        const { thumb, wrist, tip, handLength } = nearest.posture;
        this.save({
            kind: "posture",
            session: this.session,
            at: new Date().toISOString(),
            camera: this.camera,
            frameGapMs: Math.round(gapMs),
            thumb: roundedAll(thumb),
            wrist: roundedAll(wrist),
            tip: tip.map((value) => Math.round(value * 10000) / 10000),
            handLength: Math.round(handLength * 10000) / 10000,
            ...details,
        });
    }
}
