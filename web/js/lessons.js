import { isHarmless, tapCode } from "./keymap.js";

export const TARGET_MS = 1500;
const MASTERY_ATTEMPTS = 5;
const MASTERY_MAX_ERRORS = 1;
const STARTING_ITEMS = 3;
const SCROLL_STEPS_NEEDED = 3;
const CAPITAL_LETTERS = "ASDFGJKLEIRUNTO";

export const LESSON_ITEMS = [
    { id: "space", prompt: "Space", target: { code: "KC_SPC" } },
    { id: "enter", prompt: "Enter", target: { code: "KC_ENT" } },
    { id: "backspace", prompt: "Backspace", target: { code: "KC_BSPC" } },
    {
        id: "capital",
        prompt: "Capital {letter}",
        hint: "Hold Shift, then press the letter",
        target: { shift: true },
    },
    {
        id: "click",
        prompt: "Click",
        hint: "Roll the right ball a little, then click",
        target: { code: "MS_BTN1" },
    },
    {
        id: "scroll-down",
        prompt: "Scroll down",
        hint: "Roll the right ball a little, then hold ; and roll it",
        target: { scroll: 1, holdKey: "DRAG_SCROLL" },
    },
    {
        id: "scroll-up",
        prompt: "Scroll up",
        hint: "Roll the right ball a little, then hold ; and roll it",
        target: { scroll: -1, holdKey: "DRAG_SCROLL" },
    },
    { id: "tab", prompt: "Tab", target: { code: "KC_TAB" } },
    { id: "escape", prompt: "Esc", target: { code: "KC_ESC" } },
    { id: "delete", prompt: "Delete (forward)", target: { code: "KC_DEL" } },
    { id: "arrow-left", prompt: "Left arrow ←", target: { code: "KC_LEFT" } },
    { id: "arrow-down", prompt: "Down arrow ↓", target: { code: "KC_DOWN" } },
    { id: "arrow-up", prompt: "Up arrow ↑", target: { code: "KC_UP" } },
    { id: "arrow-right", prompt: "Right arrow →", target: { code: "KC_RGHT" } },
    { id: "paren", prompt: "Open paren (", target: { code: "KC_LPRN" } },
    { id: "brace", prompt: "Open brace {", target: { code: "KC_LCBR" } },
    { id: "equals", prompt: "Equals =", target: { code: "KC_EQL" } },
    { id: "exclaim", prompt: "Exclamation !", target: { code: "KC_EXLM" } },
];

export function makeChallenge(item, random = Math.random) {
    if (item.id !== "capital") {
        return { itemId: item.id, prompt: item.prompt, hint: item.hint ?? "", target: item.target };
    }
    const letter = CAPITAL_LETTERS[Math.floor(random() * CAPITAL_LETTERS.length)];
    return {
        itemId: item.id,
        prompt: item.prompt.replace("{letter}", letter),
        hint: item.hint,
        target: { code: `KC_${letter}`, shift: true },
    };
}

export function judgeKeyPress(target, code, shiftHeld) {
    if (target.code && tapCode(code) === target.code) {
        return target.shift && !shiftHeld ? "wrong" : "right";
    }
    return isHarmless(code) ? "neutral" : "wrong";
}

export function judgeScroll(target, scrolledSteps) {
    if (!target.scroll) {
        return "neutral";
    }
    if (scrolledSteps * target.scroll >= SCROLL_STEPS_NEEDED) {
        return "right";
    }
    return -scrolledSteps * target.scroll >= SCROLL_STEPS_NEEDED ? "wrong" : "neutral";
}

function median(values) {
    const sorted = [...values].sort((a, b) => a - b);
    return sorted.length ? sorted[Math.floor(sorted.length / 2)] : Infinity;
}

export class Scheduler {
    constructor(items, history = {}, random = Math.random) {
        this.items = items;
        this.history = history;
        this.random = random;
        this.unlocked = STARTING_ITEMS;
        this.lastId = null;
        while (this.unlocked < items.length && this.allUnlockedMastered()) {
            this.unlocked += 1;
        }
    }

    record(itemId, ms, errors) {
        const recent = (this.history[itemId] ??= []);
        recent.push([ms, errors]);
        recent.splice(0, recent.length - 10);
        if (this.unlocked < this.items.length && this.allUnlockedMastered()) {
            this.unlocked += 1;
            return this.items[this.unlocked - 1];
        }
        return null;
    }

    isMastered(itemId) {
        const recent = (this.history[itemId] ?? []).slice(-MASTERY_ATTEMPTS);
        if (recent.length < MASTERY_ATTEMPTS) {
            return false;
        }
        const errors = recent.filter(([, itemErrors]) => itemErrors > 0).length;
        return errors <= MASTERY_MAX_ERRORS && median(recent.map(([ms]) => ms)) <= TARGET_MS;
    }

    allUnlockedMastered() {
        return this.items.slice(0, this.unlocked).every((item) => this.isMastered(item.id));
    }

    weight(itemId) {
        const recent = (this.history[itemId] ?? []).slice(-MASTERY_ATTEMPTS);
        if (recent.length < 3) {
            return 4;
        }
        const slowness = median(recent.map(([ms]) => ms)) / TARGET_MS;
        const errorRate = recent.filter(([, errors]) => errors > 0).length / recent.length;
        return 0.5 + slowness * slowness + 3 * errorRate;
    }

    next() {
        const candidates = this.items
            .slice(0, this.unlocked)
            .filter((item) => item.id !== this.lastId || this.unlocked === 1);
        const weights = candidates.map((item) => this.weight(item.id));
        let pick = this.random() * weights.reduce((sum, weight) => sum + weight, 0);
        const chosen =
            candidates.find((_, index) => (pick -= weights[index]) <= 0) ?? candidates.at(-1);
        this.lastId = chosen.id;
        return chosen;
    }
}
