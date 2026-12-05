import { applyChanges, layersFromBoard, layoutChanges, replaceLayers } from "./layouts.js";

async function getJson(path) {
    const response = await fetch(path);
    if (!response.ok) {
        throw new Error(`Could not load ${path} (${response.status})`);
    }
    return response.json();
}

async function postJson(path, body) {
    const response = await fetch(path, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
    });
    if (!response.ok) {
        throw new Error(`Could not save to ${path} (${response.status})`);
    }
    return response.json();
}

function count(amount, noun) {
    return `${amount} ${noun}${amount === 1 ? "" : "s"}`;
}

export class KeymapSync {
    constructor({ board, layers, keycodes, notice, onKeymapChanged }) {
        Object.assign(this, { board, layers, keycodes, notice, onKeymapChanged });
        this.boardLayers = null;
    }

    async connect() {
        try {
            await this.readBoard();
            await this.offerRestoreOrProposal();
        } catch (error) {
            this.notice.show(`Could not read the keys from the keyboard: ${error.message}`);
        }
    }

    async readBoard() {
        const rows = this.layers[0].grid.length;
        const cols = this.layers[0].grid[0].length;
        const values = await this.board.via.readKeymap(this.layers.length, rows, cols);
        this.boardLayers = layersFromBoard(values, this.keycodes, this.layers);
        replaceLayers(this.layers, this.boardLayers);
        this.onKeymapChanged();
    }

    async offerRestoreOrProposal() {
        const { layout } = await getJson("/api/layout");
        if (!layout) {
            await postJson("/api/layout", { layers: this.boardLayers });
        } else {
            const missing = layoutChanges(this.boardLayers, layout.layers);
            if (missing.length) {
                this.offerRestore(missing);
                return;
            }
        }
        await this.offerProposal();
    }

    offerRestore(changes) {
        this.notice.show(
            `The keyboard's keys differ from your saved layout in ${count(changes.length, "place")}. A firmware update can do this.`,
            "Restore my layout",
            () => this.write(changes, null),
        );
    }

    async offerProposal() {
        const { proposal } = await getJson("/api/proposal");
        if (!proposal) {
            this.notice.hide();
            return;
        }
        const changes = proposal.changes.map((change) => ({
            ...change,
            layer: this.layers.findIndex((layer) => layer.name === change.layer),
        }));
        this.notice.show(
            `Proposed: ${proposal.title}. ${proposal.why.join(" ")}`,
            `Apply ${count(changes.length, "key change")}`,
            () =>
                window.confirm(
                    `${proposal.title}\n\nChange ${count(changes.length, "key")} on the keyboard now?`,
                ) && this.write(changes, proposal),
        );
    }

    boardHas(changes) {
        return (
            layoutChanges(this.boardLayers, applyChanges(this.boardLayers, changes)).length === 0
        );
    }

    async write(changes, proposal) {
        this.notice.show("Changing keys on the keyboard…");
        try {
            for (const change of changes) {
                await this.board.via.setKeycode(
                    change.layer,
                    change.row,
                    change.col,
                    this.keycodes.numberFor(change.code),
                );
            }
            await this.readBoard();
        } catch (error) {
            this.notice.show(
                `Changing keys failed: ${error.message}. Nothing was saved as your layout.`,
            );
            return;
        }
        if (!this.boardHas(changes)) {
            this.notice.show(
                "The keyboard did not keep every change. Nothing was saved as your layout.",
            );
            return;
        }
        try {
            await postJson("/api/layout", { layers: this.boardLayers });
            if (proposal) {
                await postJson("/api/proposal/applied", {});
            }
            this.notice.show(
                `Done: ${count(changes.length, "key")} changed and saved as your layout.`,
            );
        } catch (error) {
            this.notice.show(`The keys changed, but saving your layout failed: ${error.message}.`);
        }
    }
}
