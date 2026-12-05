const SIDES = { L: "left", R: "right" };

export function parseLine(line) {
    const [type, ...fields] = line.trim().split(/\s+/);
    const numbers = fields.map(Number);
    switch (type) {
        case "KEY":
            return {
                type,
                row: numbers[0],
                col: numbers[1],
                pressed: numbers[2] === 1,
                boardMs: numbers[3],
            };
        case "LAYER":
            return { type, highest: numbers[0], mask: numbers[1], boardMs: numbers[2] };
        case "MOVE":
            return {
                type,
                side: SIDES[fields[0]],
                x: numbers[1],
                y: numbers[2],
                boardMs: numbers[3],
            };
        case "SCROLL":
            return { type, vertical: numbers[0], horizontal: numbers[1], boardMs: numbers[2] };
        case "TICK":
            return { type, boardMs: numbers[0] };
        case "SPEED":
            return { type, percent: parseInt(fields[0], 10) };
        default:
            return null;
    }
}
