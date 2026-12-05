const REFRESH_EVERY_MS = 15000;

const byId = (id) => document.getElementById(id);

export function showPairing(onLanUrl) {
    const refresh = async () => {
        const response = await fetch("/api/pairing", { cache: "no-store" });
        if (!response.ok) {
            return;
        }
        const { code, devices, lanUrl } = await response.json();
        onLanUrl(lanUrl);
        byId("pairing-code").textContent = lanUrl
            ? `To pair a device, open ${lanUrl}/ on it and type ${code}. Codes change every ten minutes.`
            : "Start the coach with the iPad options (see the README) to reach it from other devices.";
        byId("paired-devices").replaceChildren(
            ...devices.map((device) => deviceRow(device, refresh)),
        );
    };
    void refresh();
    setInterval(refresh, REFRESH_EVERY_MS);
}

function deviceRow(device, refresh) {
    const row = document.createElement("li");
    const unpair = Object.assign(document.createElement("button"), {
        className: "secondary",
        textContent: "Unpair",
    });
    unpair.addEventListener("click", async () => {
        await fetch("/api/unpair", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ deviceId: device.device_id }),
        });
        await refresh();
    });
    const paired = new Date(device.paired_at * 1000).toLocaleDateString();
    row.append(`${device.name}, paired ${paired} `, unpair);
    return row;
}
