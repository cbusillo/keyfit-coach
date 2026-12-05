const MM_PER_KEY_UNIT = 19.05;
const KEYCAP_UNIT = 1;

const CUSTOM_KEYCODE_TEXT = {
    DRAG_SCROLL: {
        name: "Drag scroll",
        title: "Hold to scroll with the right ball",
        shortName: "Drag",
    },
    SNIPE: {
        name: "Precise pointer",
        title: "Hold for a slow, precise right-ball pointer",
        shortName: "Precise",
    },
    SPD_DN: {
        name: "Pointer slower",
        title: "Slow the right-ball pointer (saved)",
        shortName: "Slower",
    },
    SPD_UP: {
        name: "Pointer faster",
        title: "Speed up the right-ball pointer (saved)",
        shortName: "Faster",
    },
};

export function buildViaDefinition(layout, customNames, matrix) {
    const corners = layout.keys.flatMap((key) => key.points).map(([x, y]) => [x, -y]);
    const left = Math.min(...corners.map(([x]) => x));
    const top = Math.min(...corners.map(([, y]) => y));
    const unit = (mm) => Math.round((mm / MM_PER_KEY_UNIT) * 1000) / 1000;
    const rows = [...layout.keys]
        .sort((a, b) => b.center[1] - a.center[1] || a.center[0] - b.center[0])
        .map((key) => [
            {
                r: Math.round(rotationDegrees(key)),
                rx: unit(key.center[0] - left),
                ry: unit(-key.center[1] - top),
                x: -KEYCAP_UNIT / 2,
                y: -KEYCAP_UNIT / 2,
            },
            `${key.row},${key.col}`,
        ]);
    return {
        name: "Thumb Fit",
        vendorId: "0xCB00",
        productId: "0x0001",
        matrix,
        keycodes: ["qmk_lighting"],
        menus: [],
        customKeycodes: customNames.map((name) => {
            if (!CUSTOM_KEYCODE_TEXT[name]) {
                throw new Error(`No VIA name for the custom keycode ${name}`);
            }
            return CUSTOM_KEYCODE_TEXT[name];
        }),
        layouts: { keymap: rows },
    };
}

function rotationDegrees(key) {
    const [[x0, y0], [x1, y1]] = key.points;
    return (Math.atan2(-(y1 - y0), x1 - x0) * 180) / Math.PI;
}
