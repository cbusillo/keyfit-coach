import { ServerClock } from "./server-clock.js";

const POLL_EVERY_MS = 150;
const RATE_WINDOW_MS = 2000;
const DEVICE_EVERY_N_POLLS = 3;

async function postJson(path, body = {}) {
    const response = await fetch(path, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
    });
    return response.json();
}

export class RemoteView {
    constructor({ onFrame, onStatus, onDevice }) {
        Object.assign(this, { onFrame, onStatus, onDevice });
        this.pollCount = 0;
        this.clock = new ServerClock();
        this.timer = null;
        this.lastServerMs = 0;
        this.recentFrames = [];
    }

    get active() {
        return this.timer !== null;
    }

    async start() {
        const session = await postJson("/api/remote/start");
        await this.follow();
        return session;
    }

    async resumeIfRunning() {
        const response = await fetch("/api/remote/session", { cache: "no-store" });
        const session = await response.json();
        if (session.active) {
            await this.follow();
        }
        return session;
    }

    async follow() {
        await this.clock.sync();
        this.lastServerMs = this.clock.serverTimeAt(performance.now());
        clearInterval(this.timer);
        this.timer = setInterval(() => this.poll(), POLL_EVERY_MS);
    }

    async stop() {
        clearInterval(this.timer);
        this.timer = null;
        this.onDevice({ preview: null, device: null, wanted: {} });
        await postJson("/api/remote/stop");
    }

    control(wish) {
        return postJson("/api/remote/control", wish);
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
        this.pollCount += 1;
        if (this.pollCount % DEVICE_EVERY_N_POLLS === 0) {
            const device = await fetch("/api/remote/device", { cache: "no-store" });
            this.onDevice(await device.json());
        }
    }
}
