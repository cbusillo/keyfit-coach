export function fillTable(table, caption, headings, rows) {
    const cell = (tag, text) => Object.assign(document.createElement(tag), { textContent: text });
    const row = (tag, values) => {
        const tr = document.createElement("tr");
        tr.append(...values.map((value) => cell(tag, value)));
        return tr;
    };
    table.replaceChildren(
        cell("caption", caption),
        row("th", headings),
        ...rows.map((values) => row("td", values)),
    );
}
