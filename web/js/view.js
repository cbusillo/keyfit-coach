const SVG = "http://www.w3.org/2000/svg";
const MARGIN_MM = 12;
const FLASH_MS = 450;

function element(name, attributes, parent) {
    const node = document.createElementNS(SVG, name);
    for (const [key, value] of Object.entries(attributes)) {
        node.setAttribute(key, String(value));
    }
    parent?.appendChild(node);
    return node;
}

function svgPoint([x, y]) {
    return `${x.toFixed(2)},${(-y).toFixed(2)}`;
}

export class KeyboardView {
    constructor(svg, layout) {
        this.svg = svg;
        this.layout = layout;
        this.keyNodes = new Map();
        this.ballNodes = new Map();
        this.draw();
    }

    draw() {
        const all = [
            ...this.layout.keys.flatMap((key) => key.points),
            ...this.layout.balls.map((ball) => ball.center),
        ];
        const xs = all.map(([x]) => x);
        const ys = all.map(([, y]) => -y);
        const left = Math.min(...xs) - MARGIN_MM;
        const top = Math.min(...ys) - MARGIN_MM;
        this.svg.setAttribute(
            "viewBox",
            `${left} ${top} ${Math.max(...xs) - left + MARGIN_MM} ${Math.max(...ys) - top + MARGIN_MM}`,
        );
        for (const ball of this.layout.balls) {
            const group = element("g", { class: "ball" }, this.svg);
            element("circle", { cx: ball.center[0], cy: -ball.center[1], r: ball.radius }, group);
            this.ballNodes.set(ball.side, group);
        }
        for (const key of this.layout.keys) {
            const group = element("g", { class: `key ${key.kind}` }, this.svg);
            /** @type {number[][]} */
            const outline = key.points;
            element(
                "polygon",
                { points: outline.map((point) => svgPoint(point)).join(" ") },
                group,
            );
            const label = element("text", { x: key.center[0], y: -key.center[1] }, group);
            this.keyNodes.set(key.id, { group, label });
        }
    }

    setLabels(labelForKey) {
        for (const key of this.layout.keys) {
            const { text, inherited } = labelForKey(key);
            const node = this.keyNodes.get(key.id);
            node.label.textContent = text;
            node.label.classList.toggle("long", text.length > 4);
            node.group.classList.toggle("inherited", inherited);
        }
    }

    setPressed(keyId, pressed) {
        this.keyNodes.get(keyId)?.group.classList.toggle("pressed", pressed);
    }

    clearPressed() {
        for (const node of this.keyNodes.values()) {
            node.group.classList.remove("pressed");
        }
    }

    setMarked(className, keyIds) {
        for (const [id, node] of this.keyNodes) {
            node.group.classList.toggle(className, keyIds.includes(id));
        }
    }

    setBallMarked(className, sides) {
        for (const [side, node] of this.ballNodes) {
            node.classList.toggle(className, sides.includes(side));
        }
    }

    flashKey(keyId, className) {
        this.flash(this.keyNodes.get(keyId)?.group, className);
    }

    flashBall(side) {
        this.flash(this.ballNodes.get(side), "moving");
    }

    flash(node, className) {
        if (!node) {
            return;
        }
        node.classList.add(className);
        clearTimeout(node[`${className}Timer`]);
        node[`${className}Timer`] = setTimeout(() => node.classList.remove(className), FLASH_MS);
    }

    setRanking(rankByKeyId) {
        for (const [id, node] of this.keyNodes) {
            const rank = rankByKeyId.get(id);
            node.group.dataset.rank = rank ?? "";
        }
    }
}
