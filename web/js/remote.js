import { CameraChoice } from "./camera-choice.js";
import { CameraTracker, listCameras, meanLuma } from "./camera.js";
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
const NAME_KEY = "keyfit-coach-device-name";
const ZOOM_KEY_PREFIX = "keyfit-coach-zoom-";
const ZOOM_TOLERANCE = 0.01;
const BLOCKED_TEXT =
    "Camera blocked: iOS sends only black, probably because of remote view (Device Hub) or iPhone Mirroring. End it on the Mac; the picture comes back by itself.";
const HEALTH_EVERY_MS = 1000;
const BLACK_LUMA = 8;
const PROBLEM_AFTER_CHECKS = 3;
const VIEW_NAMES = { top: "looking down from above", front: "in front of the hands" };
const PREVIEW_LONG_SIDE = 320;
const UPLOAD_TIMEOUT_MS = 2000;
const STALE_FRAME_MS = 1500;
const IDLE_UPLOAD_MS = 300;
const PREVIEW_QUALITY = 0.6;

const byId = (id) => document.getElementById(id);
/** @returns {HTMLSelectElement} */
function cameraChoice() {
    return /** @type {HTMLSelectElement} */ (document.getElementById("camera-choice"));
}
function deviceName() {
    return localStorage.getItem(NAME_KEY) ?? deviceKind();
}

function deviceKind() {
    if (/iPhone/.test(navigator.userAgent)) {
        return "iPhone";
    }
    const iPadAsMac = /Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1;
    return /iPad/.test(navigator.userAgent) || iPadAsMac ? "iPad" : "Camera";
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
        this.view = localStorage.getItem(VIEW_KEY) ?? (deviceKind() === "iPhone" ? "top" : "front");
        this.deviceId = deviceId();
        this.name = deviceName();
        this.showView();
        this.health = null;
        this.lastFramesSeen = 0;
        this.stillChecks = 0;
        this.blackChecks = 0;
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
        setInterval(() => void this.checkHealth(), HEALTH_EVERY_MS);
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
            await this.applySavedZoom();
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
            await this.applySavedZoom();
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

    /** @returns {?MediaStreamTrack} */
    videoTrack() {
        return this.tracker.stream?.getVideoTracks()[0] ?? null;
    }

    /** @returns {?{ min: number, max: number, step: number, value: ?number }} */
    zoomRange() {
        const track = this.videoTrack();
        const capabilities = /** @type {{ zoom?: { min: number, max: number, step: number } }} */ (
            track?.getCapabilities?.() ?? {}
        );
        if (!capabilities.zoom || capabilities.zoom.min >= capabilities.zoom.max) {
            return null;
        }
        const settings = /** @type {{ zoom?: number }} */ (track.getSettings());
        return { ...capabilities.zoom, value: settings.zoom ?? null };
    }

    async applyZoom(zoom) {
        const range = this.zoomRange();
        if (!range) {
            return;
        }
        const clamped = Math.min(range.max, Math.max(range.min, zoom));
        await this.videoTrack().applyConstraints(
            /** @type {MediaTrackConstraints} */ ({ advanced: [{ zoom: clamped }] }),
        );
        localStorage.setItem(
            ZOOM_KEY_PREFIX + this.videoTrack().getSettings().deviceId,
            String(clamped),
        );
    }

    async applySavedZoom() {
        const saved = localStorage.getItem(
            ZOOM_KEY_PREFIX + this.videoTrack()?.getSettings().deviceId,
        );
        if (saved !== null) {
            await this.applyZoom(Number(saved));
        }
    }

    setup() {
        const track = this.videoTrack();
        return track ? { lens: track.label, zoom: this.zoomRange()?.value ?? null } : null;
    }

    async checkHealth() {
        if (!this.tracker.running || this.changing) {
            this.health = null;
            this.lastFramesSeen = this.tracker.framesSeen;
            return;
        }
        const video = /** @type {HTMLVideoElement} */ (byId("camera-video"));
        const framesPerSecond =
            (this.tracker.framesSeen - this.lastFramesSeen) / (HEALTH_EVERY_MS / 1000);
        this.lastFramesSeen = this.tracker.framesSeen;
        const luma = meanLuma(video);
        this.stillChecks = framesPerSecond > 0 ? 0 : this.stillChecks + 1;
        this.blackChecks = luma !== null && luma < BLACK_LUMA ? this.blackChecks + 1 : 0;
        this.health = {
            framesPerSecond,
            luma,
            firstLuma: this.tracker.firstLuma,
            problem: this.cameraProblem(video),
            error: this.tracker.lastError,
            delegate: this.tracker.delegate,
        };
        await this.recover(video);
    }

    cameraProblem(video) {
        if (this.videoTrack()?.muted) {
            return "muted";
        }
        if (video.paused) {
            return "paused";
        }
        if (this.stillChecks >= PROBLEM_AFTER_CHECKS) {
            return "noFrames";
        }
        return this.blackChecks >= PROBLEM_AFTER_CHECKS ? "black" : null;
    }

    async recover(video) {
        const problem = this.health.problem;
        if (problem === "paused" || problem === "noFrames") {
            try {
                await video.play();
            } catch {
                this.needsTap = true;
                this.showRunning(true);
                this.showStatus("The camera needs a tap to start.", "warn");
            }
            return;
        }
        if (problem !== "black") {
            return;
        }
        this.blackChecks = 0;
        if ((this.health.firstLuma ?? 0) >= BLACK_LUMA) {
            if (this.tracker.delegate === "GPU") {
                this.showStatus(
                    "The picture went black during tracking; switching to the CPU…",
                    "warn",
                );
                await this.tracker.useCpu();
            }
            return;
        }
        this.showBlocked();
    }

    showBlocked() {
        this.showStatus(BLOCKED_TEXT, "warn");
    }

    async deviceState() {
        const cameras = await listCameras();
        return {
            running:
                this.tracker.running && this.health?.framesPerSecond > 0 && !this.health?.problem,
            cameraOpen: this.tracker.running,
            health: this.health,
            current: this.videoTrack()?.getSettings().deviceId ?? null,
            zoom: this.zoomRange(),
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
        const fresh = this.queue
            .splice(0)
            .filter((frame) => this.clock.serverTimeAt(now) - frame.t < STALE_FRAME_MS);
        const body = {
            deviceId: this.deviceId,
            name: this.name,
            view: this.view,
            frames: fresh,
            setup: this.setup(),
            timing: this.timing(now),
        };
        const idle = (this.lastUploadMs ?? 0) < IDLE_UPLOAD_MS;
        if (idle && now - this.lastPreviewMs >= PREVIEW_EVERY_MS && this.tracker.running) {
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
        const nothingNew =
            !body.frames.length && !body.preview && !body.device && !body.localChange;
        if (nothingNew && !this.tracker.running) {
            return;
        }
        this.sending = true;
        try {
            await this.send(body);
        } finally {
            this.sending = false;
        }
    }

    timing(now) {
        const latest = this.tracker.latestFrame;
        return {
            capturedAt: latest ? this.clock.serverTimeAt(latest.capturedMs) : null,
            processedAt: latest ? this.clock.serverTimeAt(latest.processedMs) : null,
            sentAt: this.clock.serverTimeAt(now),
            inferenceMs: Math.round(this.tracker.inferenceMs),
            lastUploadMs: this.lastUploadMs,
        };
    }

    async send(body) {
        let response;
        const started = performance.now();
        try {
            response = await fetch("/api/remote/frames", {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify(body),
                signal: AbortSignal.timeout(UPLOAD_TIMEOUT_MS),
            });
        } catch {
            byId("remote-link").textContent = "The link to the Mac is slow; sending fresh data…";
            return;
        } finally {
            this.lastUploadMs = Math.round(performance.now() - started);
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
        void this.follow(await response.json());
    }

    async follow(reply) {
        this.reloadIfUpdated(reply);
        if (this.changing) {
            return;
        }
        const wanted = reply.wanted ?? {};
        if (wanted.name && wanted.name !== this.name) {
            this.name = wanted.name;
            localStorage.setItem(NAME_KEY, wanted.name);
            this.showView();
        }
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
            const current = this.videoTrack()?.getSettings().deviceId;
            if (current && current !== wanted.camera) {
                localStorage.setItem(CAMERA_CHOICE_KEY, wanted.camera);
                await this.switchCamera(wanted.camera, false);
            }
        }
        await this.followZoom(wanted.zoom);
    }

    async followZoom(zoom) {
        const current = this.zoomRange()?.value;
        if (
            typeof zoom === "number" &&
            current != null &&
            Math.abs(current - zoom) > ZOOM_TOLERANCE
        ) {
            await this.applyZoom(zoom);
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
        const scale = PREVIEW_LONG_SIDE / Math.max(video.videoWidth, video.videoHeight);
        canvas.width = Math.round(video.videoWidth * scale);
        canvas.height = Math.round(video.videoHeight * scale);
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
