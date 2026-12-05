import { Board } from "./board.js";
import { CameraPanel } from "./camera-panel.js";
import { Keycodes, parseCustomKeycodes } from "./keycodes.js";
import { LABELED_CODES, labelFor, parseKeymap, parseLayerNames, resolveKey } from "./keymap.js";
import { KeymapSync } from "./keymap-sync.js";
import { buildLayout } from "./layout.js";
import { LessonRunner } from "./lesson-runner.js";
import { LiveReload } from "./live-reload.js";
import { LESSON_ITEMS } from "./lessons.js";
import { KeyboardState } from "./state.js";
import { ThumbTest } from "./thumb-test.js";
import { fillTable } from "./tables.js";
import { KeyboardView } from "./view.js";

const WHEEL_MATCH_MS = 300;
const TABS = ["learn", "thumb", "camera", "results"];

const byId = (id) => document.getElementById(id);

async function fetchText(path) {
    const response = await fetch(path);
    if (!response.ok) {
        throw new Error(`Could not load ${path} (${response.status})`);
    }
    return response.text();
}

async function fetchJson(path) {
    return JSON.parse(await fetchText(path));
}

async function loadModel() {
    const [keymapSource, matrix, left, right, keycodeTable] = await Promise.all([
        fetchText("/firmware/thumbfit/keymaps/thumbfit/keymap.c"),
        fetchJson("/firmware/matrix.json"),
        fetchJson("/layout/keys-left.json"),
        fetchJson("/layout/keys-right.json"),
        fetchJson("/firmware/keycodes.json"),
    ]);
    const layers = parseKeymap(keymapSource);
    const firmwareCodes = new Set(layers.flatMap((layer) => layer.grid.flat()));
    const keycodes = new Keycodes(
        keycodeTable,
        parseLayerNames(keymapSource),
        parseCustomKeycodes(keymapSource),
        new Set([...LABELED_CODES, ...firmwareCodes]),
    );
    return { layers, keycodes, layout: buildLayout([left, right], matrix) };
}

async function saveTrial(trial) {
    const response = await fetch("/api/trials", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(trial),
    });
    if (!response.ok) {
        byId("learn-feedback").textContent =
            "Could not save that result; is the coach server still running?";
    }
}

function newSessionId() {
    return `${new Date().toISOString().slice(0, 19)}-${Math.random().toString(36).slice(2, 6)}`;
}

function historyFrom(report) {
    return Object.fromEntries(report.lesson_items.map((item) => [item.item, item.recent]));
}

function describeKey(layers, layout, row, col, code) {
    const key = layout.keys.find((candidate) => candidate.row === row && candidate.col === col);
    const where =
        key?.kind === "thumb" ? `${key.side} thumb, ${key.angle}°` : `${key?.side ?? "?"} hand`;
    return `Last key: ${labelFor(layers, code) || "(no key)"} (${where})`;
}

const notice = {
    show(text, actionLabel = "", action = null) {
        byId("notice-text").textContent = text;
        byId("notice-action").textContent = actionLabel;
        byId("notice-action").hidden = !action;
        byId("notice-action").onclick = action;
        byId("notice").hidden = false;
    },
    hide() {
        byId("notice").hidden = true;
    },
};

class App {
    constructor({ layers, keycodes, layout }) {
        this.layers = layers;
        this.layout = layout;
        this.board = new Board();
        this.keymapSync = new KeymapSync({
            board: this.board,
            layers,
            keycodes,
            notice,
            onKeymapChanged: () => {
                byId("keymap-source").textContent = "keys read from the keyboard";
                this.refreshLabels();
            },
        });
        this.state = new KeyboardState(layers);
        this.view = new KeyboardView(byId("keyboard"), layout);
        const save = (trial) => saveTrial(trial);
        this.lessons = new LessonRunner({
            board: this.board,
            state: this.state,
            view: this.view,
            layers,
            ui: this,
            save,
        });
        this.thumbTest = new ThumbTest({
            board: this.board,
            view: this.view,
            layout,
            ui: this,
            save,
        });
        this.cameraPanel = new CameraPanel({
            clock: { offset: () => this.board.clock.offset() },
            layout,
            save,
            newSessionId,
        });
        this.refreshLabels();
        this.listen();
        this.showTab(TABS.includes(location.hash.slice(1)) ? location.hash.slice(1) : "learn");
    }

    isBusy() {
        return this.lessons.running || this.thumbTest.running;
    }

    onBoard(type, handler) {
        this.board.addEventListener(
            type,
            (event) => event instanceof CustomEvent && handler(event.detail),
        );
    }

    listen() {
        this.onBoard("status", (detail) => this.showConnection(detail.connected));
        this.onBoard("via", (detail) => detail.available && this.keymapSync.connect());
        this.onBoard("KEY", (detail) => {
            this.onKey(detail);
            this.cameraPanel.onKey(detail);
        });
        this.onBoard("LAYER", (detail) => {
            this.state.setFirmwareLayers(detail.mask);
            this.refreshLabels();
        });
        this.onBoard("MOVE", (detail) => {
            this.view.flashBall(detail.side);
            this.thumbTest.onMove(detail);
            this.cameraPanel.onMove(detail);
        });
        this.onBoard("SCROLL", (detail) =>
            this.lessons.onScroll(detail, this.recentWheelDirection()),
        );
        byId("connect").addEventListener("click", () => this.board.choose());
        byId("learn-start").addEventListener("click", () => this.startLessons());
        byId("learn-stop").addEventListener("click", () => this.stopRuns());
        byId("thumb-start").addEventListener("click", () => this.startThumbTest());
        byId("thumb-stop").addEventListener("click", () => this.stopRuns());
        for (const tab of /** @type {NodeListOf<HTMLElement>} */ (
            document.querySelectorAll("nav button")
        )) {
            tab.addEventListener("click", () => this.showTab(tab.dataset.tab));
        }
        this.keepKeysOnThePage();
        if (this.board.supported) {
            this.board.watchPlugging();
            void this.board.reconnect();
        } else {
            byId("connection").textContent =
                "This browser cannot read the keyboard; open the page in Chrome";
        }
    }

    keepKeysOnThePage() {
        const block = (event) => {
            if (!event.metaKey) {
                event.preventDefault();
            }
        };
        window.addEventListener("keydown", block);
        window.addEventListener("keyup", block);
        window.addEventListener("contextmenu", (event) => event.preventDefault());
        window.addEventListener(
            "wheel",
            (event) => {
                this.lastWheel = { direction: Math.sign(event.deltaY), at: performance.now() };
                if (document.body.classList.contains("running")) {
                    event.preventDefault();
                }
            },
            {
                passive: false,
            },
        );
        document.addEventListener("click", (event) => {
            if (event.target instanceof Element) {
                event.target.closest("button")?.blur();
            }
        });
    }

    recentWheelDirection() {
        const recent = this.lastWheel && performance.now() - this.lastWheel.at < WHEEL_MATCH_MS;
        return recent ? this.lastWheel.direction : null;
    }

    onKey(event) {
        const id = `${event.row},${event.col}`;
        this.view.setPressed(id, event.pressed);
        if (event.pressed) {
            const resolved = this.state.press(event.row, event.col, event.boardMs);
            byId("last-key").textContent = describeKey(
                this.layers,
                this.layout,
                event.row,
                event.col,
                resolved.code,
            );
            this.lessons.onKeyPress(event, resolved);
        } else {
            this.state.release(event.row, event.col);
        }
        this.thumbTest.onKey(event);
        this.refreshLabels();
    }

    refreshLabels() {
        const mask = this.state.mask();
        const highest = this.state.highestLayer();
        this.view.setLabels((key) => {
            const resolved = resolveKey(this.layers, mask, key.row, key.col);
            return {
                text: labelFor(this.layers, resolved.code),
                inherited: highest > 0 && resolved.layer < highest,
            };
        });
        const name = this.layers[highest]?.name ?? "BASE";
        byId("layer-name").textContent = `${name.charAt(0)}${name.slice(1).toLowerCase()} layer`;
    }

    showConnection(connected) {
        byId("connection").textContent = connected
            ? "Keyboard connected"
            : "Keyboard not connected";
        byId("connection").className = connected ? "on" : "off";
        byId("learn-start").disabled = !connected;
        byId("thumb-start").disabled = !connected;
        if (!connected) {
            this.stopRuns();
            this.state.reset();
            this.view.clearPressed();
        }
        this.refreshLabels();
    }

    showTab(name) {
        this.stopRuns();
        history.replaceState(null, "", `#${name}`);
        for (const tab of /** @type {NodeListOf<HTMLElement>} */ (
            document.querySelectorAll("nav button")
        )) {
            tab.classList.toggle("active", tab.dataset.tab === name);
        }
        for (const panel of /** @type {NodeListOf<HTMLElement>} */ (
            document.querySelectorAll("[data-panel]")
        )) {
            panel.hidden = panel.dataset.panel !== name;
        }
        this.view.setRanking(new Map());
        if (name === "camera") {
            void this.cameraPanel.fillCameraChoices();
        }
        if (name === "results") {
            void this.showResults();
        }
    }

    setRunning(running, stopButtonId) {
        document.body.classList.toggle("running", running);
        for (const id of ["learn-start", "thumb-start"]) {
            byId(id).hidden = running;
        }
        for (const id of ["learn-stop", "thumb-stop"]) {
            byId(id).hidden = !(running && id === stopButtonId);
        }
    }

    async startLessons() {
        const report = await fetchJson("/api/report");
        this.setRunning(true, "learn-stop");
        this.lessons.start(historyFrom(report), newSessionId());
    }

    startThumbTest() {
        this.setRunning(true, "thumb-stop");
        this.thumbTest.start(newSessionId());
    }

    stopRuns() {
        this.lessons.stop();
        this.thumbTest.stop();
        this.setRunning(false);
    }

    showChallenge(challenge, scheduler) {
        byId("learn-prompt").textContent = challenge.prompt;
        byId("learn-hint").textContent = challenge.hint;
        const progress = byId("learn-progress");
        progress.replaceChildren(
            ...LESSON_ITEMS.slice(0, scheduler.unlocked).map((item, index) => {
                const entry = document.createElement("li");
                entry.textContent = item.prompt.replace(" {letter}", "s");
                entry.classList.toggle("mastered", scheduler.isMastered(item.id));
                entry.classList.toggle(
                    "new",
                    index === scheduler.unlocked - 1 && !scheduler.isMastered(item.id),
                );
                return entry;
            }),
        );
    }

    showWrong(challenge) {
        byId("learn-feedback").textContent = `Not that one. The lit key is ${challenge.prompt}.`;
        byId("learn-feedback").className = "feedback wrong";
    }

    showRight(trial, unlocked) {
        const extra = unlocked ? ` New: ${unlocked.prompt.replace(" {letter}", "s")}.` : "";
        byId("learn-feedback").textContent =
            `${(trial.ms / 1000).toFixed(2)} s${trial.errors ? "" : ", first try"}.${extra}`;
        byId("learn-feedback").className = "feedback right";
    }

    showThumbStep({ phase, key, index, total, message }) {
        const prompts = {
            arm: `Rest your thumb on the ${key?.side} ball`,
            wait: "Wait for the key to light up…",
            go: "Press the lit key",
            done: "Done. Open Results to see the ranking.",
        };
        byId("thumb-prompt").textContent = prompts[phase];
        byId("thumb-hint").textContent =
            message || (phase === "arm" ? "Roll it a little to start the next press." : "");
        byId("thumb-meter").style.width = `${phase === "done" ? 100 : (100 * index) / total}%`;
        if (phase === "done") {
            this.setRunning(false);
        }
    }

    async showResults() {
        const report = await fetchJson("/api/report");
        this.renderThumbResults(report.thumb_positions);
        this.renderLessonResults(report.lesson_items);
        this.cameraPanel.renderResults(report.posture);
        byId("results-summary").textContent = summarize(report, this.layout);
    }

    renderThumbResults(positions) {
        const ranks = new Map();
        const rows = positions.map((position) => {
            const rank =
                positions.filter(
                    (other) =>
                        other.side === position.side &&
                        other.ms_per_correct_press < position.ms_per_correct_press,
                ).length + 1;
            const key = this.layout.keys.find(
                (candidate) =>
                    candidate.kind === "thumb" &&
                    candidate.side === position.side &&
                    candidate.angle === position.angle,
            );
            if (key) {
                ranks.set(key.id, rank);
            }
            return [
                position.side,
                `${rank}`,
                `${position.angle}°`,
                `${key?.distanceMm ?? "?"} mm`,
                position.ms_per_correct_press,
                position.median_ms,
                `${Math.round(position.first_try_rate * 100)}%`,
                position.presses,
            ];
        });
        this.view.setRanking(ranks);
        fillTable(
            byId("thumb-results"),
            "Thumb keys (colors on the drawing: green is best)",
            [
                "Half",
                "Rank",
                "Position",
                "From ball",
                "ms per correct press",
                "Median ms",
                "First try",
                "Presses",
            ],
            rows,
        );
    }

    renderLessonResults(items) {
        const rows = items.map((item) => [
            actionName(item.item),
            item.recent_median_ms,
            `${Math.round(item.error_rate * 100)}%`,
            item.attempts,
            layerNote(item),
        ]);
        fillTable(
            byId("lesson-results"),
            "Lessons, slowest first",
            ["Action", "Recent ms", "Errors", "Tries", "Layer (ms after its key)"],
            rows,
        );
    }
}

function actionName(itemId) {
    const item = LESSON_ITEMS.find((candidate) => candidate.id === itemId);
    return item ? item.prompt.replace(" {letter}", "s") : itemId;
}

/**
 * @typedef {{ item: string, attempts: number, error_rate: number, recent_median_ms: number,
 *   layer: ?string, recent_layer_median_ms: ?number, recent: number[][] }} LessonItem
 */

/** @param {LessonItem} item */
function layerNote(item) {
    if (!item.layer) {
        return "";
    }
    const name = `${item.layer.charAt(0)}${item.layer.slice(1).toLowerCase()}`;
    return item.recent_layer_median_ms === null
        ? name
        : `${name}: ${item.recent_layer_median_ms} ms`;
}

function summarize(report, layout) {
    if (!report.thumb_positions.length && !report.lesson_items.length) {
        return "No results yet. Do a lesson or the thumb test first.";
    }
    const sentences = [`${report.sessions} sessions saved.`];
    for (const side of ["right", "left"]) {
        const positions = report.thumb_positions.filter((position) => position.side === side);
        if (positions.length < 2) {
            continue;
        }
        const distance = layout.keys.find(
            (key) => key.kind === "thumb" && key.side === side,
        )?.distanceMm;
        sentences.push(
            `${side === "right" ? "Right" : "Left"} thumb (keys ${distance} mm from the ball centre): best ${positions[0].angle}°, worst ${positions.at(-1).angle}°.`,
        );
    }
    return sentences.join(" ");
}

function startLiveReload(app) {
    let told = false;
    void new LiveReload({
        isBusy: () => app.isBusy(),
        onWaiting: () => {
            if (!told) {
                notice.show(
                    "An update is ready. The page reloads by itself when the lesson or test ends.",
                );
                told = true;
            }
        },
    }).start();
}

try {
    window.coach = new App(await loadModel());
    startLiveReload(window.coach);
} catch (error) {
    byId("learn-prompt").textContent = "The coach could not start.";
    byId("learn-hint").textContent = error.message;
}
