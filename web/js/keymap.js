const TRANSPARENT = "____";
const NO_KEY = "XXXX";
const MODIFIER = /^KC_[LR](SFT|CTL|ALT|GUI)$/;
const LAYER_KEY = /^MO\((\w+)\)$/;
const LAYER_TAP = /^LT\((\w+),\s*(\w+)\)$/;
const MOUSE_SETTING_KEYS = new Set(["SNIPE", "DRAG_SCROLL", "SPD_DN", "SPD_UP"]);

const LABELS = {
    KC_SPC: "Space",
    KC_ENT: "Enter",
    KC_BSPC: "Back",
    KC_DEL: "Del",
    KC_TAB: "Tab",
    KC_ESC: "Esc",
    KC_LSFT: "Shift",
    KC_RSFT: "Shift",
    KC_LCTL: "Ctrl",
    KC_RCTL: "Ctrl",
    KC_LALT: "Opt",
    KC_RALT: "Opt",
    KC_LGUI: "Cmd",
    KC_RGUI: "Cmd",
    KC_LEFT: "←",
    KC_RGHT: "→",
    KC_UP: "↑",
    KC_DOWN: "↓",
    KC_PGUP: "PgUp",
    KC_PGDN: "PgDn",
    KC_HOME: "Home",
    KC_END: "End",
    KC_GRV: "`",
    KC_MINS: "-",
    KC_EQL: "=",
    KC_LBRC: "[",
    KC_RBRC: "]",
    KC_BSLS: "\\",
    KC_SCLN: ";",
    KC_QUOT: "'",
    KC_COMM: ",",
    KC_DOT: ".",
    KC_SLSH: "/",
    KC_EXLM: "!",
    KC_AT: "@",
    KC_HASH: "#",
    KC_DLR: "$",
    KC_PERC: "%",
    KC_CIRC: "^",
    KC_AMPR: "&",
    KC_ASTR: "*",
    KC_LPRN: "(",
    KC_RPRN: ")",
    KC_UNDS: "_",
    KC_PLUS: "+",
    KC_LCBR: "{",
    KC_RCBR: "}",
    KC_PIPE: "|",
    MS_BTN1: "Click",
    MS_BTN2: "Right click",
    MS_BTN3: "Middle",
    SNIPE: "Precise",
    DRAG_SCROLL: "Scroll",
    SPD_DN: "Slower",
    SPD_UP: "Faster",
    QK_BOOT: "Flash",
    [NO_KEY]: "",
};

export const LABELED_CODES = new Set(Object.keys(LABELS));

export function parseLayerNames(source) {
    return source
        .match(/enum layers \{([^}]*)}/)[1]
        .split(",")
        .map((name) => name.trim());
}

export function parseKeymap(source) {
    const layerNames = parseLayerNames(source);
    const layers = [];
    for (const block of source.matchAll(/\[(_\w+)] = \{[^\n]*\n([\s\S]*?)\n\s*},/g)) {
        const grid = [...block[2].matchAll(/\{([^{}]*)}/g)].map((row) =>
            row[1].split(",").map((code) => code.trim()),
        );
        layers[layerNames.indexOf(block[1])] = { name: block[1].slice(1), grid };
    }
    return layers;
}

export function resolveKey(layers, mask, row, col) {
    for (let index = layers.length - 1; index >= 0; index -= 1) {
        const active = index === 0 || ((mask >> index) & 1) === 1;
        const code = active ? layers[index].grid[row][col] : TRANSPARENT;
        if (code !== TRANSPARENT) {
            return { code, layer: index };
        }
    }
    return { code: NO_KEY, layer: 0 };
}

export function holdLayerName(code) {
    return (code.match(LAYER_KEY) ?? code.match(LAYER_TAP))?.[1] ?? null;
}

export function tapCode(code) {
    return code.match(LAYER_TAP)?.[2] ?? code;
}

export function isLayerTap(code) {
    return LAYER_TAP.test(code);
}

export function layerIndexOf(layers, code) {
    const name = holdLayerName(code);
    return name ? layers.findIndex((layer) => `_${layer.name}` === name) : -1;
}

export function findLayerKeys(layers, layerIndex) {
    const name = `_${layers[layerIndex].name}`;
    const found = [];
    layers[0].grid.forEach((row, rowIndex) =>
        row.forEach(
            (code, colIndex) =>
                holdLayerName(code) === name &&
                found.push({ row: rowIndex, col: colIndex, layer: 0 }),
        ),
    );
    return found;
}

export function isModifier(code) {
    return MODIFIER.test(code);
}

export function isShift(code) {
    return code === "KC_LSFT" || code === "KC_RSFT";
}

export function isLayerKey(code) {
    return holdLayerName(code) !== null;
}

export function isHarmless(code) {
    return (
        code === NO_KEY ||
        code === TRANSPARENT ||
        isModifier(code) ||
        isLayerKey(code) ||
        MOUSE_SETTING_KEYS.has(code)
    );
}

export function labelFor(layers, code) {
    if (code in LABELS) {
        return LABELS[code];
    }
    const layerIndex = layerIndexOf(layers, code);
    if (layerIndex >= 0 && isLayerTap(code)) {
        return `${labelFor(layers, tapCode(code))}/${titleCase(layers[layerIndex].name)}`;
    }
    if (layerIndex >= 0) {
        return titleCase(layers[layerIndex].name);
    }
    return code.replace(/^KC_/, "");
}

function titleCase(name) {
    return name.charAt(0) + name.slice(1).toLowerCase();
}

export function findKeysFor(layers, code) {
    const found = [];
    layers.forEach((layer, layerIndex) => {
        layer.grid.forEach((row, rowIndex) =>
            row.forEach(
                (cell, colIndex) =>
                    (cell === code || tapCode(cell) === code) &&
                    found.push({ row: rowIndex, col: colIndex, layer: layerIndex }),
            ),
        );
    });
    return found;
}
