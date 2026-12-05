const REFRESH_EVERY_MS = 3000;

const byId = (id) => document.getElementById(id);

const post = (path, body) =>
    fetch(path, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
    });

export function showPairing(onLanUrl) {
    const refresh = async () => {
        const response = await fetch("/api/pairing", { cache: "no-store" });
        if (!response.ok) {
            return;
        }
        const { code, devices, requests, lanUrl } = await response.json();
        onLanUrl(lanUrl);
        byId("pairing-code").textContent = lanUrl
            ? `To pair a device, open ${lanUrl}/ on it and allow it here. If that doesn't work, type ${code} there instead (codes change every ten minutes).`
            : "Start the coach with the iPad options (see the README) to reach it from other devices.";
        byId("paired-devices").replaceChildren(
            ...devices.map((device) => deviceRow(device, refresh)),
        );
        showRequests(requests, refresh);
    };
    void refresh();
    setInterval(refresh, REFRESH_EVERY_MS);
}

function showRequests(requests, refresh) {
    const banner = byId("pair-requests");
    banner.hidden = requests.length === 0;
    banner.replaceChildren(...requests.map((request) => requestRow(request, refresh)));
}

function requestRow(request, refresh) {
    const row = document.createElement("span");
    const answer = (path) => async () => {
        await post(path, { requestId: request.requestId });
        await refresh();
    };
    row.append(
        `${request.name} ${request.tag} wants to use the coach. `,
        button("Allow", answer("/api/pair/approve")),
        button("Deny", answer("/api/pair/deny"), "secondary"),
    );
    return row;
}

function button(text, onClick, className = "") {
    const element = Object.assign(document.createElement("button"), {
        textContent: text,
        className,
    });
    element.addEventListener("click", onClick);
    return element;
}

function deviceRow(device, refresh) {
    const row = document.createElement("li");
    const unpair = button(
        "Unpair",
        async () => {
            await post("/api/unpair", { deviceId: device.device_id });
            await refresh();
        },
        "secondary",
    );
    const paired = new Date(device.paired_at * 1000).toLocaleDateString();
    row.append(`${device.name}, paired ${paired} `, unpair);
    return row;
}
