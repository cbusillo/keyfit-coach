const WINDOW_MS = 30000;
const RESET_JUMP_MS = 1000;

export class BoardClock {
    samples = [];

    observe(pageMs, boardMs) {
        const offset = pageMs - boardMs;
        if (this.samples.length && Math.abs(offset - this.offset()) > RESET_JUMP_MS) {
            this.samples = [];
        }
        this.samples.push({ pageMs, offset });
        while (this.samples[0].pageMs < pageMs - WINDOW_MS) {
            this.samples.shift();
        }
    }

    offset() {
        return Math.min(...this.samples.map((sample) => sample.offset));
    }

    isSynced() {
        return this.samples.length > 0;
    }

    boardTimeAt(pageMs) {
        return pageMs - this.offset();
    }
}
