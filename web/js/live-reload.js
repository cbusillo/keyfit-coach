const CHECK_EVERY_MS = 1000;
const BUSY_HEARTBEAT_MS = 5000;

export function reloadDecision(loaded, latest, busy) {
    const changed = latest.version !== loaded.version || latest.boot !== loaded.boot;
    if (!changed) {
        return latest.restartPending && busy ? "wait" : "none";
    }
    return busy ? "wait" : "reload";
}

export class LiveReload {
    constructor({ isBusy, onWaiting }) {
        Object.assign(this, { isBusy, onWaiting });
        this.loaded = null;
        this.lastBusyReportMs = -Infinity;
        this.reportedBusy = false;
        this.pageId = Math.random().toString(36).slice(2, 10);
        addEventListener("pagehide", () =>
            navigator.sendBeacon(
                "/api/page-state",
                JSON.stringify({ page: this.pageId, testing: false }),
            ),
        );
    }

    async start() {
        const state = await this.readState();
        if (!state?.reload) {
            return;
        }
        this.loaded = state;
        setInterval(() => this.check(), CHECK_EVERY_MS);
    }

    async readState() {
        try {
            const response = await fetch("/api/version", { cache: "no-store" });
            return response.ok ? await response.json() : null;
        } catch {
            return null;
        }
    }

    async check() {
        const busy = this.isBusy();
        this.reportBusy(busy);
        const latest = await this.readState();
        if (!latest) {
            return;
        }
        const decision = reloadDecision(this.loaded, latest, busy);
        if (decision === "reload") {
            location.reload();
        } else if (decision === "wait") {
            this.onWaiting();
        }
    }

    reportBusy(busy) {
        const now = performance.now();
        if (
            busy === this.reportedBusy &&
            (!busy || now - this.lastBusyReportMs < BUSY_HEARTBEAT_MS)
        ) {
            return;
        }
        this.reportedBusy = busy;
        this.lastBusyReportMs = now;
        void fetch("/api/page-state", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ page: this.pageId, testing: busy }),
        }).catch(() => null);
    }
}
