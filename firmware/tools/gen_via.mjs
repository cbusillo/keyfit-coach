// Writes firmware/via.json, the definition usevia.app loads for the Thumb Fit. Usage: node firmware/tools/gen_via.mjs
import { readFileSync, writeFileSync } from "node:fs";

import { parseCustomKeycodes } from "../../web/js/keycodes.js";
import { parseKeymap } from "../../web/js/keymap.js";
import { buildLayout } from "../../web/js/layout.js";
import { buildViaDefinition } from "../../web/js/via-definition.js";

const repoFile = (path) => new URL(`../../${path}`, import.meta.url);
const readJson = (path) => JSON.parse(readFileSync(repoFile(path), "utf8"));
const keymapSource = readFileSync(repoFile("firmware/thumbfit/keymaps/thumbfit/keymap.c"), "utf8");
const layout = buildLayout(
    [readJson("layout/keys-left.json"), readJson("layout/keys-right.json")],
    readJson("firmware/matrix.json"),
);
const [base] = parseKeymap(keymapSource);
const matrix = { rows: base.grid.length, cols: base.grid[0].length };
const definition = buildViaDefinition(layout, parseCustomKeycodes(keymapSource), matrix);
writeFileSync(repoFile("firmware/via.json"), `${JSON.stringify(definition, null, 1)}\n`);
