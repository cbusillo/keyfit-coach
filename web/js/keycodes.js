const NO_KEY = "XXXX";
const TRANSPARENT = "____";
const MOMENTARY = 0x5220;
const MOMENTARY_LAST = 0x523f;
const KB_FIRST = 0x7e00;
const LAYER_KEY = /^MO\((\w+)\)$/;

export function parseCustomKeycodes(source) {
    const body = source.match(/enum custom_keycodes \{([^}]*)}/)[1];
    return body.split(",").map((entry) => entry.split("=")[0].trim());
}

export class Keycodes {
    constructor(table, layerNames, customNames, preferredNames) {
        this.table = table;
        this.layerNames = layerNames;
        this.customNames = customNames;
        this.names = new Map();
        for (const [name, value] of Object.entries(table)) {
            const current = this.names.get(value);
            if (!current || isBetterName(name, current, preferredNames)) {
                this.names.set(value, name);
            }
        }
    }

    numberFor(name) {
        if (name === NO_KEY) {
            return this.table.KC_NO;
        }
        if (name === TRANSPARENT) {
            return this.table.KC_TRNS;
        }
        const layerKey = name.match(LAYER_KEY);
        if (layerKey) {
            return MOMENTARY | this.layerNames.indexOf(layerKey[1]);
        }
        const custom = this.customNames.indexOf(name);
        if (custom >= 0) {
            return KB_FIRST + custom;
        }
        if (name in this.table) {
            return this.table[name];
        }
        throw new Error(`Unknown keycode ${name}`);
    }

    /** @param {number} value */
    nameFor(value) {
        if (value === this.table.KC_NO) {
            return NO_KEY;
        }
        if (value === this.table.KC_TRNS) {
            return TRANSPARENT;
        }
        if (value >= MOMENTARY && value <= MOMENTARY_LAST && this.layerNames[value - MOMENTARY]) {
            return `MO(${this.layerNames[value - MOMENTARY]})`;
        }
        if (value >= KB_FIRST && this.customNames[value - KB_FIRST]) {
            return this.customNames[value - KB_FIRST];
        }
        return this.names.get(value) ?? `0x${value.toString(16).padStart(4, "0")}`;
    }
}

function isBetterName(name, current, preferredNames) {
    const preferred = preferredNames.has(name);
    if (preferred !== preferredNames.has(current)) {
        return preferred;
    }
    return name.length < current.length || (name.length === current.length && name < current);
}
