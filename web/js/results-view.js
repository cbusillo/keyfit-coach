import { fillTable } from "./tables.js";

const byId = (id) => document.getElementById(id);
const percent = (rate) => `${Math.round(rate * 100)}%`;

function thumbKey(layout, side, angle) {
    return layout.keys.find(
        (key) => key.kind === "thumb" && key.side === side && key.angle === angle,
    );
}

export function renderThumbResults(layout, view, positions) {
    const ranks = new Map();
    const rows = positions.map((position) => {
        const ranked = positions.filter((other) => other.side === position.side && other.enough);
        const rank = position.enough ? ranked.indexOf(position) + 1 : null;
        const key = thumbKey(layout, position.side, position.angle);
        if (key && rank) {
            ranks.set(key.id, rank);
        }
        return [
            position.side,
            rank ?? "not enough yet",
            `${position.angle}°`,
            `${key?.distanceMm ?? "?"} mm`,
            position.median_ms,
            position.ms_low === null ? "–" : `${position.ms_low}–${position.ms_high}`,
            percent(position.first_try_rate),
            position.median_movement_ms ?? "–",
            position.presses,
        ];
    });
    view.setRanking(ranks);
    fillTable(
        byId("thumb-results"),
        "Thumb keys, by median press time (needs 12 presses per key; colors on the drawing: green is best)",
        [
            "Half",
            "Rank",
            "Position",
            "From ball",
            "Median ms",
            "Middle half ms",
            "First try",
            "Move ms (left)",
            "Presses",
        ],
        rows,
    );
}

export function renderWrongKeys(misses) {
    fillTable(
        byId("thumb-misses"),
        "Thumb test: aimed at one key, hit another",
        ["Half", "Aimed at", "Hit instead", "Times"],
        misses.map((miss) => [miss.side, `${miss.aimed_angle}°`, miss.hit, miss.count]),
    );
}

export function renderTrustCheck(rows) {
    fillTable(
        byId("trust-results"),
        "Camera check: spread of 20 identical presses against how much thumb keys differ",
        ["Camera", "Angle", "Presses", "Spread", "Keys differ", "Verdict"],
        rows.map((row) => [
            row.view === "top" ? "iPhone (above)" : "iPad (front)",
            row.angle,
            row.samples,
            row.spread === null ? "–" : `${row.spread}°`,
            row.key_difference === null ? "–" : `${row.key_difference}°`,
            row.verdict,
        ]),
    );
}

export function renderTapHold(keys) {
    fillTable(
        byId("tap-hold-results"),
        "Hold keys: a likely misfire is a hold followed by Backspace within a second",
        ["Key", "Uses", "Held", "Likely misfires"],
        keys.map((key) => [key.key, key.uses, key.holds, key.likely_misfires]),
    );
}

export function summarize(report, layout) {
    if (!report.thumb_positions.length && !report.lesson_items.length) {
        return "No results yet. Do a lesson or the thumb test first.";
    }
    const sentences = [`${report.sessions} sessions saved.`];
    for (const side of ["right", "left"]) {
        const ranked = report.thumb_positions.filter(
            (position) => position.side === side && position.enough,
        );
        if (ranked.length < 2) {
            sentences.push(
                `${side === "right" ? "Right" : "Left"} thumb: not enough presses to rank yet.`,
            );
            continue;
        }
        const distance = thumbKey(layout, side, ranked[0].angle)?.distanceMm;
        sentences.push(
            `${side === "right" ? "Right" : "Left"} thumb (keys ${distance} mm from the ball centre): quickest ${ranked[0].angle}°, slowest ${ranked.at(-1).angle}°.`,
        );
    }
    sentences.push("The v2 thumb keys are chosen after three days of thumb tests.");
    return sentences.join(" ");
}
