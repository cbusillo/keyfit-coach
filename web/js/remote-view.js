import { ServerClock } from "./server-clock.js";

const POLL_EVERY_MS = 150;
const RATE_WINDOW_MS = 2000;
const DEVICE_EVERY_N_POLLS = 3;

export class RemoteView {
    constructor({ onFrame, onStatus, onDevice }) {
        Object.assign(this, { onFrame, onStatus, onDevice });
        this.pollCount = 0;
        this.clock = new ServerClock();
        this.timer = null;
        this.lastServerMs = 0;
        this.recentFrames = [];
    }

    async follow() {
        await this.clock.sync();
        this.lastServerMs = this.clock.serverTimeAt(performance.now());
        clearInterval(this.timer);
        this.timer = setInterval(() => this.poll().catch(() => null), POLL_EVERY_MS);
    }

    control(wish) {
        return fetch("/api/remote/control", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify(wish),
        });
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
