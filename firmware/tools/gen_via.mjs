// Writes firmware/via.json, the definition usevia.app loads for the Thumb Fit. Usage: node firmware/tools/gen_via.mjs
import { readFileSync, writeFileSync } from "node:fs";
import { argv } from "node:process";
import { fileURLToPath } from "node:url";

import { parseCustomKeycodes } from "./via/keycodes.js";
import { parseKeymap } from "./via/keymap.js";
import { buildLayout } from "./via/layout.js";
import { buildViaDefinition } from "./via/via-definition.js";

const repoFile = (path) => new URL(`../../${path}`, import.meta.url);
const readJson = (path) => JSON.parse(readFileSync(repoFile(path), "utf8"));

export const VIA_FILE = "firmware/via.json";

export function viaDefinitionFromRepo() {
    const keymapSource = readFileSync(
        repoFile("firmware/thumbfit/keymaps/thumbfit/keymap.c"),
        "utf8",
    );
    const layout = buildLayout(
        [readJson("layout/keys-left.json"), readJson("layout/keys-right.json")],
        readJson("firmware/matrix.json"),
    );
    const [base] = parseKeymap(keymapSource);
    const matrix = { rows: base.grid.length, cols: base.grid[0].length };
    return buildViaDefinition(layout, parseCustomKeycodes(keymapSource), matrix);
}

export const committedViaDefinition = () => readJson(VIA_FILE);

if (argv[1] === fileURLToPath(import.meta.url)) {
    writeFileSync(repoFile(VIA_FILE), `${JSON.stringify(viaDefinitionFromRepo(), null, 1)}\n`);
}
