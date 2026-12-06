import { ServerClock } from "./server-clock.js";

const MS_PER_MINUTE = 60000;
const CHARACTERS_PER_WORD = 5;

export const PASSAGES = [
    "The kettle clicked off while the rain kept tapping on the window. She poured two cups, found the old notebook, and wrote down 14 small things to fix before Friday.",
    "Most bikes in the shed needed air, a little oil, and patience. He checked each chain, tightened three loose bolts, and rode the blue one around the block twice.",
    "Our team met at 9 to plan the move. Boxes go in the van first, then the desk and chairs; the plants ride up front, where nobody will sit on them by mistake.",
    "A quiet morning is a good time to practice. Keep your eyes on the words, let your hands find the keys, and do not rush; speed comes later, all by itself.",
];

export function wordsPerMinute(correctCharacters, elapsedMs) {
    return elapsedMs > 0
        ? correctCharacters / CHARACTERS_PER_WORD / (elapsedMs / MS_PER_MINUTE)
        : 0;
}

export function isTypingKey(event) {
    return event.key.length === 1 && !event.metaKey && !event.ctrlKey && !event.altKey;
}

export class BaselineTyping {
    constructor({ save, show, done, newSessionId }) {
        Object.assign(this, { save, show, done, newSessionId });
        this.clock = new ServerClock();
        this.running = false;
        this.passageIndex = 0;
        window.addEventListener("keydown", (event) => this.onKeyDown(event));
    }

    async start(keyboard) {
        await this.clock.sync();
        Object.assign(this, {
            keyboard,
            session: this.newSessionId(),
            text: PASSAGES[this.passageIndex % PASSAGES.length],
            position: 0,
            mistakes: 0,
            firstMs: null,
            lastMs: null,
            wrongAtPosition: false,
            running: true,
        });
        this.passageIndex += 1;
        this.show(this.text, 0, false);
    }

    stop() {
        this.running = false;
    }

    onKeyDown(event) {
        if (!this.running || !isTypingKey(event)) {
            return;
        }
        const expected = this.text[this.position];
        const correct = event.key === expected;
        this.record(event, expected, correct);
        if (!correct) {
            this.mistakes += 1;
            this.wrongAtPosition = true;
            this.show(this.text, this.position, true);
            return;
        }
        this.position += 1;
        this.wrongAtPosition = false;
        this.show(this.text, this.position, false);
        if (this.position === this.text.length) {
            this.finish();
        }
    }

    record(event, expected, correct) {
        this.firstMs ??= event.timeStamp;
        const sincePreviousMs =
            this.lastMs === null ? null : Math.round(event.timeStamp - this.lastMs);
        if (correct) {
            this.lastMs = event.timeStamp;
        }
        this.save({
            kind: "baseKey",
            purpose: "baseline",
            keyboard: this.keyboard,
            session: this.session,
            t: Math.round(this.clock.serverTimeAt(event.timeStamp)),
            expected,
            typed: event.key,
            code: event.code,
            correct,
            retry: this.wrongAtPosition,
            ms: correct && !this.wrongAtPosition ? sincePreviousMs : null,
        });
    }

    finish() {
        this.running = false;
        const elapsedMs = this.lastMs - this.firstMs;
        const summary = {
            kind: "baseline",
            purpose: "baseline",
            keyboard: this.keyboard,
            session: this.session,
            at: new Date().toISOString(),
            characters: this.text.length,
            mistakes: this.mistakes,
            seconds: Math.round(elapsedMs / 100) / 10,
            wordsPerMinute: Math.round(wordsPerMinute(this.text.length, elapsedMs) * 10) / 10,
            accuracy:
                Math.round((this.text.length / (this.text.length + this.mistakes)) * 1000) / 1000,
        };
        this.save(summary);
        this.done(summary);
    }
}
