import { ServerClock } from "./server-clock.js";

const POLL_EVERY_MS = 150;
const RATE_WINDOW_MS = 2000;

async function postJson(path) {
    const response = await fetch(path, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: "{}",
    });
    return response.json();
}

export class RemoteView {
    constructor({ onFrame, onStatus }) {
        Object.assign(this, { onFrame, onStatus });
        this.clock = new ServerClock();
        this.timer = null;
        this.lastServerMs = 0;
        this.recentFrames = [];
    }

    get active() {
        return this.timer !== null;
    }

    async start() {
        await this.clock.sync();
        const session = await postJson("/api/remote/start");
        this.lastServerMs = this.clock.serverTimeAt(performance.now());
        this.timer = setInterval(() => this.poll(), POLL_EVERY_MS);
        return session;
    }

    async stop() {
        clearInterval(this.timer);
        this.timer = null;
        await postJson("/api/remote/stop");
    }

    async poll() {
        const response = await fetch(`/api/remote/frames?since=${this.lastServerMs}`, {
            cache: "no-store",
        });
        const { frames } = await response.json();
        for (const frame of frames) {
            this.lastServerMs = Math.max(this.lastServerMs, frame.t);
            this.onFrame(this.clock.pageTimeAt(frame.t), frame.posture);
        }
        const now = performance.now();
        this.recentFrames.push(...frames.map(() => now));
        this.recentFrames = this.recentFrames.filter((at) => at > now - RATE_WINDOW_MS);
        this.onStatus(this.recentFrames.length / (RATE_WINDOW_MS / 1000));
    }
}
