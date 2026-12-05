export function layersFromBoard(values, keycodes, firmwareLayers) {
    return firmwareLayers.map((layer, index) => ({
        name: layer.name,
        grid: values[index].map((row) => row.map((value) => keycodes.nameFor(value))),
    }));
}

export function layoutChanges(from, to) {
    const changes = [];
    to.forEach((layer, layerIndex) =>
        layer.grid.forEach((row, rowIndex) =>
            row.forEach((code, colIndex) => {
                if (from[layerIndex]?.grid[rowIndex]?.[colIndex] !== code) {
                    changes.push({ layer: layerIndex, row: rowIndex, col: colIndex, code });
                }
            }),
        ),
    );
    return changes;
}

export function applyChanges(layers, changes) {
    const next = layers.map((layer) => ({
        name: layer.name,
        grid: layer.grid.map((row) => [...row]),
    }));
    for (const change of changes) {
        next[change.layer].grid[change.row][change.col] = change.code;
    }
    return next;
}

export function replaceLayers(target, source) {
    source.forEach((layer, index) => {
        target[index].grid = layer.grid;
    });
}
