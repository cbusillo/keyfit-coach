import { afterPaint } from "./paint.js";

export const REPEATS_PER_KEY = 4;
const MIN_WAIT_MS = 700;
const MAX_WAIT_MS = 1500;
const SIDES = ["right", "left"];

export function planTrials(thumbKeys, repeats = REPEATS_PER_KEY, random = Math.random) {
    const plan = [];
    for (const side of SIDES) {
        const keys = thumbKeys.filter((key) => key.side === side);
        let bag = [];
        for (let round = 0; round < repeats; round += 1) {
            bag = shuffled(keys, random);
            if (plan.length && bag[0] === plan.at(-1)) {
                bag.push(bag.shift());
            }
            plan.push(...bag);
        }
    }
    return plan;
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
    }

    start(session) {
        this.session = session;
        this.plan = planTrials(this.layout.keys.filter((key) => key.kind === "thumb"));
        this.index = 0;
        this.running = true;
        this.arm();
    }

    stop() {
        this.running = false;
        clearTimeout(this.waitTimer);
        this.view.setMarked("target", []);
        this.view.setBallMarked("step", []);
    }

    get key() {
        return this.plan[this.index];
    }

    arm(message = "") {
        this.phase = "arm";
        this.misses = [];
        this.view.setMarked("target", []);
        this.view.setBallMarked("step", [this.key.side]);
        this.ui.showThumbStep({
            phase: "arm",
            key: this.key,
            index: this.index,
            total: this.plan.length,
            message,
        });
    }

    onMove(event) {
        if (!this.running || this.phase !== "arm" || event.side !== this.key.side) {
            return;
        }
        this.phase = "wait";
        this.view.setBallMarked("step", []);
        this.ui.showThumbStep({
            phase: "wait",
            key: this.key,
            index: this.index,
            total: this.plan.length,
        });
        const waitMs = MIN_WAIT_MS + Math.random() * (MAX_WAIT_MS - MIN_WAIT_MS);
        this.waitTimer = setTimeout(() => this.go(), waitMs);
    }

    async go() {
        this.phase = "go";
        this.promptBoardMs = null;
        this.view.setMarked("target", [this.key.id]);
        this.ui.showThumbStep({
            phase: "go",
            key: this.key,
            index: this.index,
            total: this.plan.length,
        });
        this.promptBoardMs = this.board.clock.boardTimeAt(await afterPaint());
    }

    onKey(event) {
        if (!this.running) {
            return;
        }
        const id = `${event.row},${event.col}`;
        if (this.phase === "wait" && event.pressed) {
            clearTimeout(this.waitTimer);
            this.arm("Too soon: wait for the key to light up.");
        } else if (this.phase === "go" && event.pressed && this.promptBoardMs !== null) {
            this.judgePress(event, id);
        } else if (this.phase === "release" && !event.pressed && id === this.key.id) {
            this.finishTrial(event.boardMs);
        }
    }

    judgePress(event, id) {
        if (id !== this.key.id) {
            const missed = this.layout.keys.find((key) => key.id === id);
            this.misses.push({ row: event.row, col: event.col, angle: missed?.angle ?? null });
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
            session: this.session,
            at: new Date().toISOString(),
            side: this.key.side,
            angle: this.key.angle,
            distanceMm: this.key.distanceMm,
            ms: Math.max(0, Math.round(this.pressBoardMs - this.promptBoardMs)),
            holdMs: Math.round(releaseBoardMs - this.pressBoardMs),
            misses: this.misses,
        });
        this.index += 1;
        if (this.index >= this.plan.length) {
            this.stop();
            this.ui.showThumbStep({ phase: "done", total: this.plan.length });
            return;
        }
        this.arm();
    }
}
