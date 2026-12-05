const ANSWER_EVERY_MS = 2000;
const REQUEST_KEY = "keyfit-pair-request";

const byId = (id) => document.getElementById(id);
const codeInput = /** @type {HTMLInputElement} */ (byId("pair-code"));
const next = new URLSearchParams(location.search).get("next");
const name = /iPhone/.test(navigator.userAgent)
    ? "iPhone"
    : /iPad|Macintosh.*Mobile/.test(navigator.userAgent)
      ? "iPad"
      : "Mac";

const post = (path, body) =>
    fetch(path, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
    });

const goOn = () =>
    location.assign(next && next.startsWith("/") && !next.startsWith("//") ? next : "/");

const say = (text, canAskAgain = false) => {
    byId("pair-waiting").textContent = text;
    byId("pair-again").hidden = !canAskAgain;
};

async function askTheMac() {
    say("Asking the Mac…");
    const response = await post("/api/pair/ask", { name });
    if (!response.ok) {
        say(
            "The Mac has too many waiting requests. Deny the old ones there, then ask again.",
            true,
        );
        return;
    }
    const asked = await response.json();
    sessionStorage.setItem(REQUEST_KEY, JSON.stringify(asked));
    waitForTheMac(asked);
}

function waitForTheMac({ secret, tag }) {
    say(
        `On the Mac's coach page, click Allow next to "${name} ${tag}". This page carries on by itself.`,
    );
    void waitForAnswer(secret);
}

async function waitForAnswer(secret) {
    const { state } = await (await post("/api/pair/answer", { secret })).json();
    if (state !== "waiting") {
        sessionStorage.removeItem(REQUEST_KEY);
    }
    if (state === "approved") {
        goOn();
    } else if (state === "denied") {
        say("The Mac said no.", true);
    } else if (state === "unknown") {
        say("The request ran out before anyone answered.", true);
    } else {
        setTimeout(() => waitForAnswer(secret), ANSWER_EVERY_MS);
    }
}

byId("pair-again").addEventListener("click", () => void askTheMac());

byId("pair-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    const response = await post("/api/pair", { code: codeInput.value, name });
    if (!response.ok) {
        byId("pair-status").textContent =
            "That code didn't work. Codes last ten minutes and work once; check the Mac for the current one.";
        return;
    }
    goOn();
});

const waiting = sessionStorage.getItem(REQUEST_KEY);
if (waiting) {
    waitForTheMac(JSON.parse(waiting));
} else {
    void askTheMac();
}
