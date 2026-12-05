import { findKeysFor, findLayerKeys, labelFor } from "./keymap.js";
import { LESSON_ITEMS, Scheduler, judgeKeyPress, judgeScroll, makeChallenge } from "./lessons.js";
import { afterPaint } from "./paint.js";

const NEXT_DELAY_MS = 700;

export class LessonRunner {
    constructor({ board, state, view, layers, ui, save }) {
        Object.assign(this, { board, state, view, layers, ui, save });
        this.running = false;
        this.mouseLayer = layers.findIndex((layer) => layer.name === "MOUSE");
    }

    start(history, session) {
        this.session = session;
        this.scheduler = new Scheduler(LESSON_ITEMS, history);
        this.running = true;
        void this.nextChallenge();
    }

    stop() {
        this.running = false;
        clearTimeout(this.nextTimer);
        this.view.setMarked("target", []);
        this.view.setMarked("step", []);
        this.view.setBallMarked("target", []);
        this.view.setBallMarked("step", []);
    }

    async nextChallenge() {
        if (!this.running) {
            return;
        }
        this.challenge = makeChallenge(this.scheduler.next());
        this.errors = 0;
        this.wrong = [];
        this.scrolled = 0;
        this.promptBoardMs = null;
        this.ui.showChallenge(this.challenge, this.scheduler);
        this.markTarget();
        const paintedAt = await afterPaint();
        if (this.board.clock.isSynced()) {
            this.promptBoardMs = this.board.clock.boardTimeAt(paintedAt);
        }
    }

    markTarget() {
        const { target } = this.challenge;
        const litCode = target.code ?? target.holdKey;
        const targetKeys = litCode ? findKeysFor(this.layers, litCode) : [];
        const stepKeys = targetKeys.flatMap((key) => this.layerKeysFor(key.layer));
        if (target.shift) {
            const shifts = [
                ...findKeysFor(this.layers, "KC_LSFT"),
                ...findKeysFor(this.layers, "KC_RSFT"),
            ];
            stepKeys.push(...shifts.filter((key) => key.layer === 0));
        }
        this.view.setMarked(
            "target",
            targetKeys.map((key) => `${key.row},${key.col}`),
        );
        this.view.setMarked(
            "step",
            stepKeys.map((key) => `${key.row},${key.col}`),
        );
        this.view.setBallMarked("target", []);
        this.view.setBallMarked(
            "step",
            targetKeys.some((key) => key.layer === this.mouseLayer) ? ["right"] : [],
        );
    }

    layerKeysFor(layerIndex) {
        if (layerIndex <= 0 || layerIndex === this.mouseLayer) {
            return [];
        }
        return findLayerKeys(this.layers, layerIndex);
    }

    onKeyPress(event, resolved) {
        if (!this.running || this.promptBoardMs === null) {
            return;
        }
        const verdict = judgeKeyPress(this.challenge.target, resolved.code, this.state.shiftHeld());
        if (verdict === "wrong") {
            this.errors += 1;
            this.wrong.push({
                label: labelFor(this.layers, resolved.code),
                row: event.row,
                col: event.col,
                layer: this.layers[resolved.layer].name,
                ms: Math.round(event.boardMs - this.promptBoardMs),
            });
            this.view.flashKey(`${event.row},${event.col}`, "wrong");
            this.ui.showWrong(this.challenge);
        } else if (verdict === "right") {
            this.view.flashKey(`${event.row},${event.col}`, "right");
            this.finish(event.boardMs, resolved.layer, { row: event.row, col: event.col });
        }
    }

    onScroll(event, pageDirection) {
        if (!this.running || this.promptBoardMs === null) {
            return;
        }
        this.scrolled += Math.abs(event.vertical) * (pageDirection ?? -Math.sign(event.vertical));
        const verdict = judgeScroll(this.challenge.target, this.scrolled);
        if (verdict === "wrong") {
            this.errors += 1;
            this.wrong.push("scrolled the other way");
            this.scrolled = 0;
            this.ui.showWrong(this.challenge);
        } else if (verdict === "right") {
            this.finish(event.boardMs, 0, null);
        }
    }

    finish(boardMs, layerIndex, key) {
        const layerKey = layerIndex > 0 ? this.state.heldLayerKey() : null;
        const trial = {
            kind: "lesson",
            session: this.session,
            at: new Date().toISOString(),
            item: this.challenge.itemId,
            prompt: this.challenge.prompt,
            ms: Math.max(0, Math.round(boardMs - this.promptBoardMs)),
            errors: this.errors,
            wrong: this.wrong,
            key,
            purpose: "practice",
            layer: layerIndex > 0 ? this.layers[layerIndex].name : null,
            layerMs: layerKey ? Math.round(boardMs - layerKey.boardMs) : null,
        };
        this.save(trial);
        const unlocked = this.scheduler.record(trial.item, trial.ms, trial.errors);
        this.promptBoardMs = null;
        this.ui.showRight(trial, unlocked);
        this.nextTimer = setTimeout(() => this.nextChallenge(), NEXT_DELAY_MS);
    }
}
