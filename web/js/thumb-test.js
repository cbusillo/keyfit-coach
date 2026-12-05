import { afterPaint } from "./paint.js";

export const REPEATS_PER_KEY = 4;
export const TRUST_PRESSES = 20;
const MIN_WAIT_MS = 700;
const MAX_WAIT_MS = 1500;
const START_ANGLE = 10;

export function startKey(thumbKeys, side) {
    return thumbKeys.find((key) => key.side === side && key.angle === START_ANGLE);
}

export function planTrials(thumbKeys, repeats = REPEATS_PER_KEY, random = Math.random) {
    const leftStart = startKey(thumbKeys, "left");
    const blocks = {
        right: thumbKeys.filter((key) => key.side === "right"),
        left: thumbKeys.filter((key) => key.side === "left" && key !== leftStart),
    };
    const plan = [];
    for (let round = 0; round < repeats; round += 1) {
        for (const side of ["right", "left"]) {
            const block = shuffled(blocks[side], random);
            if (plan.length && block[0] === plan.at(-1)) {
                block.push(block.shift());
            }
            plan.push(...block);
        }
    }
    return plan;
}

export function planTrust(thumbKeys) {
    return Array.from({ length: TRUST_PRESSES }, () => startKey(thumbKeys, "right"));
}

function shuffled(items, random) {
    const copy = [...items];
    for (let index = copy.length - 1; index > 0; index -= 1) {
        const other = Math.floor(random() * (index + 1));
        [copy[index], copy[other]] = [copy[other], copy[index]];
    }
    return copy;
}

export class ThumbTest {
    constructor({ board, view, layout, ui, save }) {
        Object.assign(this, { board, view, layout, ui, save });
        this.running = false;
        this.mode = "thumb";
        this.thumbKeys = layout.keys.filter((key) => key.kind === "thumb");
    }

    start(session, mode = "thumb") {
        this.session = session;
        this.mode = mode;
        this.plan = mode === "trust" ? planTrust(this.thumbKeys) : planTrials(this.thumbKeys);
        this.index = 0;
        this.running = true;
        this.arm();
    }

    stop() {
        this.running = false;
        clearTimeout(this.waitTimer);
        this.view.setMarked("target", []);
        this.view.setMarked("step", []);
        this.view.setBallMarked("step", []);
    }

    get key() {
        return this.plan[this.index];
    }

    get startsFromKey() {
        return this.key.side === "left";
    }

    get startId() {
        return startKey(this.thumbKeys, this.key.side).id;
    }

    step(phase, message = "") {
        this.phase = phase;
        this.ui.showThumbStep({
            phase,
            key: this.key,
            fromKey: this.startsFromKey,
            index: this.index,
            total: this.plan.length,
            message,
        });
    }

    arm(message = "") {
        this.misses = [];
        this.startReleaseMs = null;
        this.view.setMarked("target", []);
        this.view.setMarked("step", this.startsFromKey ? [this.startId] : []);
        this.view.setBallMarked("step", this.startsFromKey ? [] : [this.key.side]);
        this.step("arm", message);
    }

    onMove(event) {
        if (
            !this.running ||
            this.phase !== "arm" ||
            this.startsFromKey ||
            event.side !== this.key.side
        ) {
            return;
        }
        this.ready();
    }

    ready() {
        this.view.setBallMarked("step", []);
        this.view.setMarked("step", [this.key.id]);
        this.step("wait");
        const waitMs = MIN_WAIT_MS + Math.random() * (MAX_WAIT_MS - MIN_WAIT_MS);
        this.waitTimer = setTimeout(() => this.go(), waitMs);
    }

    async go() {
        this.promptBoardMs = null;
        this.view.setMarked("step", []);
        this.view.setMarked("target", [this.key.id]);
        this.step("go");
        this.promptBoardMs = this.board.clock.boardTimeAt(await afterPaint());
    }

    onKey(event) {
        if (!this.running) {
            return;
        }
        const id = `${event.row},${event.col}`;
        if (this.phase === "arm" && this.startsFromKey && event.pressed && id === this.startId) {
            this.ready();
        } else if (this.phase === "wait" && (event.pressed || id === this.startId)) {
            clearTimeout(this.waitTimer);
            this.arm("Too soon: wait for Go.");
        } else if (this.phase === "go" && !event.pressed && id === this.startId) {
            this.startReleaseMs = event.boardMs;
        } else if (this.phase === "go" && event.pressed && this.promptBoardMs !== null) {
            this.judgePress(event, id);
        } else if (this.phase === "release" && !event.pressed && id === this.key.id) {
            this.finishTrial(event.boardMs);
        }
    }

    judgePress(event, id) {
        if (id !== this.key.id) {
            const missed = this.layout.keys.find((key) => key.id === id);
            this.misses.push({
                row: event.row,
                col: event.col,
                side: missed?.side ?? null,
                angle: missed?.angle ?? null,
                ms: Math.round(event.boardMs - this.promptBoardMs),
            });
            this.view.flashKey(id, "wrong");
            return;
        }
        this.phase = "release";
        this.pressBoardMs = event.boardMs;
        this.view.flashKey(id, "right");
    }

    finishTrial(releaseBoardMs) {
        this.save({
            kind: "thumb",
            mode: this.mode,
            session: this.session,
            at: new Date().toISOString(),
            side: this.key.side,
            angle: this.key.angle,
            key: { row: this.key.row, col: this.key.col },
            distanceMm: this.key.distanceMm,
            start: this.startsFromKey ? "key" : "ball",
            ms: Math.max(0, Math.round(this.pressBoardMs - this.promptBoardMs)),
            movementMs:
                this.startReleaseMs === null
                    ? null
                    : Math.max(0, Math.round(this.pressBoardMs - this.startReleaseMs)),
            holdMs: Math.round(releaseBoardMs - this.pressBoardMs),
            misses: this.misses,
            purpose: "measure",
        });
        this.index += 1;
        if (this.index >= this.plan.length) {
            this.stop();
            this.step("done");
            return;
        }
        this.arm();
    }
}
