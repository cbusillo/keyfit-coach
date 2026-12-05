import { isLayerKey, isShift, layerIndexOf, resolveKey } from "./keymap.js";

export class KeyboardState {
    constructor(layers) {
        this.layers = layers;
        this.firmwareMask = null;
        this.held = new Map();
    }

    setFirmwareLayers(mask) {
        this.firmwareMask = mask;
    }

    mask() {
        if (this.firmwareMask !== null) {
            return this.firmwareMask;
        }
        let mask = 1;
        for (const entry of this.held.values()) {
            const layerIndex = layerIndexOf(this.layers, entry.code);
            if (layerIndex > 0) {
                mask |= 1 << layerIndex;
            }
        }
        return mask;
    }

    highestLayer() {
        return 31 - Math.clz32(this.mask() || 1);
    }

    press(row, col, boardMs) {
        const resolved = { ...resolveKey(this.layers, this.mask(), row, col), boardMs };
        this.held.set(`${row},${col}`, resolved);
        return resolved;
    }

    release(row, col) {
        const id = `${row},${col}`;
        const entry = this.held.get(id);
        this.held.delete(id);
        return entry;
    }

    shiftHeld() {
        return [...this.held.values()].some((entry) => isShift(entry.code));
    }

    heldLayerKey() {
        return [...this.held.values()].filter((entry) => isLayerKey(entry.code)).at(-1) ?? null;
    }

    reset() {
        this.held.clear();
        this.firmwareMask = null;
    }
}
