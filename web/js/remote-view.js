import { ServerClock } from "./server-clock.js";

const POLL_EVERY_MS = 150;
const RATE_WINDOW_MS = 2000;
const DEVICES_EVERY_N_POLLS = 3;

export class RemoteView {
    constructor({ onFrame, onDevices }) {
        Object.assign(this, { onFrame, onDevices });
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

    control(deviceId, wish) {
        return fetch("/api/remote/control", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ deviceId, ...wish }),
        });
    }

    framesPerSecond(deviceId) {
        const count = this.recentFrames.filter((frame) => frame.deviceId === deviceId).length;
        return count / (RATE_WINDOW_MS / 1000);
    }

    async poll() {
        const response = await fetch(`/api/remote/frames?since=${this.lastServerMs}`, {
            cache: "no-store",
        });
        const { frames } = await response.json();
        const now = performance.now();
        for (const frame of frames) {
            this.lastServerMs = Math.max(this.lastServerMs, frame.t);
            this.recentFrames.push({ at: now, deviceId: frame.deviceId });
            this.onFrame(this.clock.pageTimeAt(frame.t), frame);
        }
        this.recentFrames = this.recentFrames.filter((frame) => frame.at > now - RATE_WINDOW_MS);
        this.pollCount += 1;
        if (this.pollCount % DEVICES_EVERY_N_POLLS === 0) {
            const reply = await fetch("/api/remote/devices", { cache: "no-store" });
            const { devices } = await reply.json();
            this.onDevices(devices);
        }
    }
}
