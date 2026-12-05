import { isLayerTap, tapCode } from "./keymap.js";

export const TAPPING_TERM_MS = 200;
export const MISFIRE_WINDOW_MS = 1000;
const REPORT_EVERY_MS = 60000;

export class TapHoldCounter {
    constructor({ save, session }) {
        Object.assign(this, { save, session });
        this.held = new Map();
        this.lastHold = null;
        this.counts = new Map();
    }

    countsFor(code) {
        if (!this.counts.has(code)) {
            this.counts.set(code, { uses: 0, holds: 0, likelyMisfires: 0 });
        }
        return this.counts.get(code);
    }

    onPress(keyId, code, boardMs) {
        for (const pressed of this.held.values()) {
            pressed.otherKeyPressed = true;
        }
        if (
            tapCode(code) === "KC_BSPC" &&
            this.lastHold &&
            boardMs - this.lastHold.releaseMs <= MISFIRE_WINDOW_MS
        ) {
            this.countsFor(this.lastHold.code).likelyMisfires += 1;
        }
        this.lastHold = null;
        if (isLayerTap(code)) {
            this.held.set(keyId, { code, pressMs: boardMs, otherKeyPressed: false });
        }
    }

    onRelease(keyId, boardMs) {
        const pressed = this.held.get(keyId);
        if (!pressed) {
            return;
        }
        this.held.delete(keyId);
        const counts = this.countsFor(pressed.code);
        const wasHold = pressed.otherKeyPressed || boardMs - pressed.pressMs >= TAPPING_TERM_MS;
        counts.uses += 1;
        if (wasHold) {
            counts.holds += 1;
            this.lastHold = { code: pressed.code, releaseMs: boardMs };
        }
    }

    flush() {
        for (const [code, counts] of this.counts) {
            if (counts.uses || counts.likelyMisfires) {
                this.save({ kind: "tapHold", session: this.session, key: code, ...counts });
            }
        }
        this.counts.clear();
    }

    reportRegularly() {
        setInterval(() => this.flush(), REPORT_EVERY_MS);
        addEventListener("pagehide", () => this.flush());
    }
}
