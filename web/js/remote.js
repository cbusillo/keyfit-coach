import { CameraChoice } from "./camera-choice.js";
import { CameraTracker, listCameras } from "./camera.js";
import { perHandReadout, trackingStatus } from "./hand-status.js";
import { measureView } from "./posture.js";
import { ServerClock } from "./server-clock.js";

const TICK_MS = 100;
const DEVICE_STATE_EVERY_MS = 1000;
const PREVIEW_EVERY_MS = 500;
const RESYNC_EVERY_MS = 10000;
const STATUS_EVERY_MS = 250;
const CAMERA_CHOICE_KEY = "keyfit-coach-ipad-camera";
const RUNNING_KEY = "keyfit-coach-ipad-running";
const WATCHING_KEY = "keyfit-coach-ipad-watching";
const VIEW_KEY = "keyfit-coach-device-view";
const DEVICE_ID_KEY = "keyfit-coach-device-id";
const VIEW_NAMES = { top: "looking down from above", front: "in front of the hands" };
const PREVIEW_WIDTH = 320;
const PREVIEW_QUALITY = 0.6;

const byId = (id) => document.getElementById(id);
/** @returns {HTMLSelectElement} */
function cameraChoice() {
    return /** @type {HTMLSelectElement} */ (document.getElementById("camera-choice"));
}
function deviceName() {
    if (/iPhone/.test(navigator.userAgent)) {
        return "iPhone";
    }
    return /iPad|Macintosh.*Mobile/.test(navigator.userAgent) ? "iPad" : "Camera";
}

function deviceId() {
    const saved = localStorage.getItem(DEVICE_ID_KEY);
    if (saved) {
        return saved;
    }
    const created = crypto.randomUUID();
    localStorage.setItem(DEVICE_ID_KEY, created);
    return created;
}

const degrees = (value) => (value === null || value === undefined ? "–" : `${Math.round(value)}°`);

class RemoteCamera {
    constructor() {
        this.clock = new ServerClock();
        this.queue = [];
        this.lastStatusMs = 0;
        this.lastStateMs = -Infinity;
        this.lastPreviewMs = -Infinity;
        this.loadedVersion = null;
        this.localChange = null;
        this.needsTap = false;
        this.changing = false;
        this.watching = localStorage.getItem(WATCHING_KEY) ?? "right";
        this.view = localStorage.getItem(VIEW_KEY) ?? (deviceName() === "iPhone" ? "top" : "front");
        this.deviceId = deviceId();
        this.name = deviceName();
        this.showView();
        this.tracker = new CameraTracker({
            video: byId("camera-video"),
            canvas: byId("camera-overlay"),
            measure: (hands, pose, aspect) =>
                measureView(hands, pose, aspect, { view: this.view, watching: this.watching }),
            onPosture: (captureMs, posture, status) => this.onPosture(captureMs, posture, status),
        });
        this.choice = new CameraChoice({
            select: cameraChoice(),
            storageKey: CAMERA_CHOICE_KEY,
            onSwitch: (deviceId) => this.switchCamera(deviceId, true),
        });
        byId("camera-start").addEventListener("click", () => this.startFromHere());
        byId("camera-stop").addEventListener("click", () => this.stopFromHere());
        byId("camera-tap").addEventListener("click", () => this.startFromHere());
        void this.connect();
    }

    async connect() {
        try {
            const roundTripMs = await this.clock.sync();
            byId("remote-link").textContent =
                `Connected to the Mac (clock within ${Math.ceil(roundTripMs / 2)} ms)`;
        } catch {
            byId("remote-link").textContent = "Can't reach the Mac yet; retrying…";
        }
        setInterval(() => this.tick(), TICK_MS);
        setInterval(() => this.clock.sync().catch(() => null), RESYNC_EVERY_MS);
        if (localStorage.getItem(RUNNING_KEY) === "1") {
            await this.start();
        }
    }

    async startFromHere() {
        this.localChange = { running: true };
        await this.start();
    }

    stopFromHere() {
        this.localChange = { running: false };
        this.stop();
    }

    async start(deviceId = null) {
        this.showStatus("Starting the camera and loading the hand tracker…", "");
        this.changing = true;
        try {
            const opened = await this.tracker.start(
                deviceId ? { deviceId } : this.choice.firstRequest(),
            );
            await this.choice.fill(opened.deviceId);
            localStorage.setItem(RUNNING_KEY, "1");
            this.needsTap = false;
            this.showRunning(true);
        } catch (error) {
            this.tracker.stop();
            this.needsTap = true;
            this.showRunning(false);
            this.showStatus(`The camera needs a tap to start (${error.message}).`, "warn");
        } finally {
            this.changing = false;
        }
    }

    stop() {
        this.tracker.stop();
        this.queue = [];
        localStorage.setItem(RUNNING_KEY, "0");
        this.showRunning(false);
        this.showStatus("Camera off.", "");
    }

    async switchCamera(deviceId, fromHere) {
        if (fromHere) {
            this.localChange = { ...this.localChange, camera: deviceId };
        }
        if (!this.tracker.running) {
            return;
        }
        this.showStatus("Switching camera…", "");
        this.changing = true;
        try {
            const opened = await this.tracker.start({ deviceId });
            cameraChoice().value = opened.deviceId ?? deviceId;
        } finally {
            this.changing = false;
        }
    }

    showRunning(running) {
        byId("camera-start").hidden = running;
        byId("camera-stop").hidden = !running;
        byId("camera-tap").hidden = !this.needsTap;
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
                `thumb bend ${degrees(hand.thumb.cmc)} / ${degrees(hand.thumb.mcp)} / ${degrees(hand.thumb.ip)}, ` +
                `spread ${degrees(hand.spread)}, wrist sideways ${degrees(hand.wristSideways)}, up ${degrees(hand.wristUp)}.`,
        );
    }

    async deviceState() {
        const cameras = await listCameras();
        return {
            running: this.tracker.running,
            current: this.tracker.stream?.getVideoTracks()[0]?.getSettings().deviceId ?? null,
            needsTap: this.needsTap,
            watching: this.watching,
            cameras: cameras.map((camera) => ({ deviceId: camera.deviceId, label: camera.label })),
        };
    }

    async tick() {
        if (this.sending) {
            return;
        }
        const now = performance.now();
        const body = {
            deviceId: this.deviceId,
            name: this.name,
            view: this.view,
            frames: this.queue.splice(0),
        };
        if (now - this.lastPreviewMs >= PREVIEW_EVERY_MS && this.tracker.running) {
            body.preview = this.previewImage();
            this.lastPreviewMs = now;
        }
        if (now - this.lastStateMs >= DEVICE_STATE_EVERY_MS) {
            body.device = await this.deviceState();
            this.lastStateMs = now;
        }
        if (this.localChange) {
            body.localChange = this.localChange;
            this.localChange = null;
        }
        if (!body.frames.length && !body.preview && !body.device && !body.localChange) {
            return;
        }
        this.sending = true;
        try {
            await this.send(body);
        } finally {
            this.sending = false;
        }
    }

    async send(body) {
        let response;
        try {
            response = await fetch("/api/remote/frames", {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify(body),
            });
        } catch {
            byId("remote-link").textContent = "Lost the Mac for a moment; reconnecting…";
            return;
        }
        if (response.redirected) {
            location.reload();
            return;
        }
        if (response.status === 403) {
            byId("remote-link").textContent =
                "Not signed in: open this page through the coach's address and sign in.";
            return;
        }
        if (!response.ok) {
            byId("remote-link").textContent = "The Mac is restarting; reconnecting…";
            return;
        }
        byId("remote-link").textContent = "Connected to the Mac";
        await this.follow(await response.json());
    }

    async follow(reply) {
        this.reloadIfUpdated(reply);
        if (this.changing) {
            return;
        }
        const wanted = reply.wanted ?? {};
        if (wanted.view && wanted.view !== this.view) {
            this.view = wanted.view;
            this.queue = [];
            localStorage.setItem(VIEW_KEY, wanted.view);
            this.showView();
        }
        if (wanted.watching && wanted.watching !== this.watching) {
            this.watching = wanted.watching;
            localStorage.setItem(WATCHING_KEY, wanted.watching);
        }
        if (wanted.running === true && !this.tracker.running && !this.needsTap) {
            await this.start(wanted.camera);
        } else if (wanted.running === false && this.tracker.running) {
            this.stop();
        } else if (wanted.camera && this.tracker.running) {
            const current = this.tracker.stream?.getVideoTracks()[0]?.getSettings().deviceId;
            if (current && current !== wanted.camera) {
                localStorage.setItem(CAMERA_CHOICE_KEY, wanted.camera);
                await this.switchCamera(wanted.camera, false);
            }
        }
    }

    reloadIfUpdated({ version, testing }) {
        if (!version) {
            return;
        }
        this.loadedVersion ??= version;
        if (version === this.loadedVersion) {
            return;
        }
        if (testing) {
            byId("remote-update").hidden = false;
            return;
        }
        location.reload();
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

    showView() {
        document.title = `KeyFit coach camera: ${this.name}`;
        byId("device-title").textContent = `KeyFit coach camera: ${this.name}`;
        byId("device-view").textContent =
            `The Mac uses this camera as the view ${VIEW_NAMES[this.view]}.`;
    }

    showStatus(text, kind) {
        byId("camera-status").textContent = text;
        byId("camera-status").className = `hint ${kind}`;
    }
}

new RemoteCamera();
