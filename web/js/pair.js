const byId = (id) => document.getElementById(id);
const codeInput = /** @type {HTMLInputElement} */ (byId("pair-code"));
const nameInput = /** @type {HTMLInputElement} */ (byId("pair-name"));
const next = new URLSearchParams(location.search).get("next");

nameInput.value = /iPad|Macintosh.*Mobile/.test(navigator.userAgent) ? "iPad" : "This Mac";

document.getElementById("pair-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    const response = await fetch("/api/pair", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ code: codeInput.value, name: nameInput.value }),
    });
    if (!response.ok) {
        byId("pair-status").textContent =
            "That code didn't work. Codes last ten minutes; check the Mac for the current one and try again.";
        return;
    }
    location.assign(next && next.startsWith("/") && !next.startsWith("//") ? next : "/");
});
