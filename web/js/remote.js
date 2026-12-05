import { CameraChoice } from "./camera-choice.js";
import { CameraTracker } from "./camera.js";
import { perHandReadout, trackingStatus } from "./hand-status.js";
import { topViewFrom } from "./posture.js";
import { ServerClock } from "./server-clock.js";

const SEND_EVERY_MS = 100;
const RESYNC_EVERY_MS = 10000;
const STATUS_EVERY_MS = 250;
const VIEW = "front";
const CAMERA_CHOICE_KEY = "keyfit-coach-ipad-camera";
const PREVIEW_EVERY_MS = 500;
const PREVIEW_WIDTH = 320;
const PREVIEW_QUALITY = 0.6;

const byId = (id) => document.getElementById(id);
/** @returns {HTMLSelectElement} */
function cameraChoice() {
    return /** @type {HTMLSelectElement} */ (document.getElementById("camera-choice"));
}
const degrees = (value) => (value === null || value === undefined ? "–" : `${Math.round(value)}°`);
const code = new URLSearchParams(location.search).get("code") ?? "";

class RemoteCamera {
    constructor() {
        this.clock = new ServerClock();
        this.queue = [];
        this.timers = [];
        this.lastStatusMs = 0;
        this.tracker = new CameraTracker({
            video: byId("camera-video"),
            canvas: byId("camera-overlay"),
            measure: topViewFrom,
            onPosture: (captureMs, posture, status) => this.onPosture(captureMs, posture, status),
        });
        this.choice = new CameraChoice({
            select: cameraChoice(),
            storageKey: CAMERA_CHOICE_KEY,
            role: "front",
            onSwitch: (deviceId) => this.switchCamera(deviceId),
        });
        byId("camera-start").addEventListener("click", () => this.start());
        byId("camera-stop").addEventListener("click", () => this.stop());
    }

    async switchCamera(deviceId) {
        if (!this.tracker.running) {
            return;
        }
        this.showStatus("Switching camera…", "");
        await this.tracker.start({ deviceId });
    }

    async start() {
        this.showStatus("Starting the camera and loading the hand tracker…", "");
        try {
            const roundTripMs = await this.clock.sync();
            const opened = await this.tracker.start(this.choice.firstRequest());
            await this.choice.fill(opened.deviceId);
            byId("remote-link").textContent =
                `Connected to the Mac (clock within ${Math.ceil(roundTripMs / 2)} ms)`;
            this.timers = [
                setInterval(() => this.send(), SEND_EVERY_MS),
                setInterval(() => this.clock.sync(), RESYNC_EVERY_MS),
                setInterval(() => this.sendPreview(), PREVIEW_EVERY_MS),
            ];
            byId("camera-start").hidden = true;
            byId("camera-stop").hidden = false;
        } catch (error) {
            this.stop();
            this.showStatus(`The camera did not start: ${error.message}`, "warn");
        }
    }

    stop() {
        this.timers.forEach(clearInterval);
        this.timers = [];
        this.tracker.stop();
        this.queue = [];
        byId("camera-start").hidden = false;
        byId("camera-stop").hidden = true;
    }

    onPosture(captureMs, posture, status) {
        if (posture) {
            this.queue.push({ t: this.clock.serverTimeAt(captureMs), posture });
        }
        if (performance.now() - this.lastStatusMs < STATUS_EVERY_MS) {
            return;
        }
        this.lastStatusMs = performance.now();
        const { text, kind } = trackingStatus(status, "Check the placement steps.");
        this.showStatus(kind === "good" ? `${text} Sending angles to the Mac.` : text, kind);
        byId("camera-readout").textContent = perHandReadout(
            posture,
            (hand) =>
                `thumb spread ${degrees(hand.thumbSpread)}, wrist sideways ${degrees(hand.wristSideways)}.`,
        );
    }

    previewImage() {
        const video = /** @type {HTMLVideoElement} */ (byId("camera-video"));
        if (!video.videoWidth) {
            return null;
        }
        const canvas = document.createElement("canvas");
        canvas.width = PREVIEW_WIDTH;
        canvas.height = Math.round((PREVIEW_WIDTH * video.videoHeight) / video.videoWidth);
        const context = canvas.getContext("2d");
        context.drawImage(video, 0, 0, canvas.width, canvas.height);
        context.drawImage(
            /** @type {HTMLCanvasElement} */ (byId("camera-overlay")),
            0,
            0,
            canvas.width,
            canvas.height,
        );
        return canvas.toDataURL("image/jpeg", PREVIEW_QUALITY);
    }

    async sendPreview() {
        const image = this.previewImage();
        if (!image) {
            return;
        }
        await fetch("/api/remote/preview", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ code, image }),
        });
    }

    async send() {
        if (!this.queue.length) {
            return;
        }
        const frames = this.queue.splice(0);
        const response = await fetch("/api/remote/frames", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ code, view: VIEW, frames }),
        });
        if (response.status === 403) {
            this.stop();
            this.showStatus(
                "This session ended on the Mac. Open the new link from the Mac's Camera tab.",
                "warn",
            );
        }
    }

    showStatus(text, kind) {
        byId("camera-status").textContent = text;
        byId("camera-status").className = `hint ${kind}`;
    }
}

new RemoteCamera();
