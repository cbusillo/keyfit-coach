import { CameraChoice } from "./camera-choice.js";
import { CameraTracker } from "./camera.js";
import { perHandReadout, trackingStatus } from "./hand-status.js";
import { measureView } from "./posture.js";
import { PostureRecorder } from "./posture-recorder.js";
import { showPairing } from "./pairing-panel.js";
import { RemoteView } from "./remote-view.js";
import { fillTable } from "./tables.js";

const STATUS_EVERY_MS = 250;
const REMOTE_FRAME_WAIT_MS = 1500;
const CAMERA_CHOICE_KEY = "keyfit-coach-camera";
const CAMERA_RUNNING_KEY = "keyfit-coach-camera-running";
const MEASUREMENT_LIMITS =
    "Each angle comes from the camera that sees it best: from above (iPhone), the thumb's spread and the wrist's sideways bend; from the front (iPad), the thumb tip's height compared with the ball. Thumb bends come from both. Wrist bending up is rough from either view. Without a calibration board each angle is within about 5 to 10 degrees. Heights are in hand lengths (wrist to middle knuckle).";

const byId = (id) => document.getElementById(id);
/** @returns {HTMLSelectElement} */
function cameraChoice() {
    return /** @type {HTMLSelectElement} */ (document.getElementById("camera-choice"));
}
const degrees = (value) => (value === null || value === undefined ? "–" : `${Math.round(value)}°`);

/** @returns {HTMLSelectElement} */
function watchSelect(id) {
    return /** @type {HTMLSelectElement} */ (document.getElementById(id));
}

function rememberChoice(select, storageKey) {
    select.value = localStorage.getItem(storageKey) ?? select.value;
    select.addEventListener("change", () => localStorage.setItem(storageKey, select.value));
}

export class CameraPanel {
    constructor({ clock, layout, save, newSessionId }) {
        this.newSessionId = newSessionId;
        this.session = null;
        this.ipadConnected = false;
        this.ipadDevice = null;
        this.lanUrl = null;
        this.recorder = new PostureRecorder({ clock, layout, save, view: "top" });
        this.topRecorder = new PostureRecorder({
            clock,
            layout,
            save,
            view: "front",
            frameWaitMs: REMOTE_FRAME_WAIT_MS,
        });
        this.remote = new RemoteView({
            onFrame: (pageMs, posture) => posture && this.topRecorder.addFrame(pageMs, posture),
            onStatus: (framesPerSecond) => this.showRemoteRate(framesPerSecond),
            onDevice: (snapshot) => this.showRemoteDevice(snapshot),
        });
        this.tracker = new CameraTracker({
            video: byId("camera-video"),
            canvas: byId("camera-overlay"),
            measure: (hands, pose, aspect) =>
                measureView(hands, pose, aspect, {
                    view: "top",
                    watching: watchSelect("camera-watch").value,
                }),
            onPosture: (captureMs, posture, status) => this.onPosture(captureMs, posture, status),
        });
        this.lastStatusMs = 0;
        rememberChoice(watchSelect("camera-watch"), "keyfit-coach-iphone-watching");
        watchSelect("remote-watch").addEventListener("change", (event) => {
            if (event.target instanceof HTMLSelectElement) {
                void this.remote.control({ watching: event.target.value });
            }
        });
        byId("camera-start").addEventListener("click", () => this.start());
        byId("remote-camera-start").addEventListener("click", () =>
            this.remote.control({ running: true }),
        );
        byId("remote-camera-stop").addEventListener("click", () =>
            this.remote.control({ running: false }),
        );
        byId("remote-camera").addEventListener("change", (event) => {
            if (event.target instanceof HTMLSelectElement) {
                void this.remote.control({ camera: event.target.value, running: true });
            }
        });
        this.choice = new CameraChoice({
            select: cameraChoice(),
            storageKey: CAMERA_CHOICE_KEY,
            role: "side",
            onSwitch: (deviceId) => this.switchCamera(deviceId),
        });
        showPairing((url) => (this.lanUrl = url));
        byId("camera-refresh").addEventListener("click", () => this.fillCameraChoices());
        navigator.mediaDevices.addEventListener("devicechange", () => this.fillCameraChoices());
        void this.resumeAfterReload();
    }

    async resumeAfterReload() {
        await this.remote.follow();
        if (localStorage.getItem(CAMERA_RUNNING_KEY) === "1") {
            await this.start();
        }
    }

    async fillCameraChoices() {
        await this.choice.fill(
            this.tracker.stream?.getVideoTracks()[0]?.getSettings().deviceId ?? null,
        );
    }

    async switchCamera(deviceId) {
        if (!this.tracker.running) {
            return;
        }
        this.showStatus("Switching camera…", "");
        const opened = await this.tracker.start({ deviceId });
        this.recorder.camera = opened.label;
    }

    async start() {
        this.showStatus("Starting the camera and loading the hand tracker…", "");
        try {
            const opened = await this.tracker.start(this.choice.firstRequest());
            this.recorder.start(this.sharedSession(), opened.label);
            localStorage.setItem(CAMERA_RUNNING_KEY, "1");
            await this.choice.fill(opened.deviceId);
            byId("camera-start").hidden = true;
            byId("camera-stop").hidden = false;
        } catch (error) {
            this.tracker.stop();
            this.showStatus(`The camera did not start: ${error.message}`, "warn");
        }
    }

    sharedSession() {
        if (!this.tracker.running && !this.ipadConnected) {
            this.session = null;
        }
        this.session ??= this.newSessionId();
        return this.session;
    }

    onKey(event) {
        this.recorder.onKey(event);
        this.topRecorder.onKey(event);
    }

    onMove(event) {
        this.recorder.onMove(event);
        this.topRecorder.onMove(event);
    }

    /**
     * @param {{ preview: ?{ image: string }, device: ?{ running: boolean, current: ?string, needsTap: boolean, watching: ?string,
     *   cameras: { deviceId: string, label: string }[] } }} snapshot
     */
    showRemoteDevice({ preview, device }) {
        this.ipadConnected = Boolean(device);
        if (device && !this.topRecorder.session) {
            this.topRecorder.start(this.sharedSession(), "iPad");
        } else if (!device && this.topRecorder.session) {
            this.topRecorder.stop();
        }
        const image = /** @type {HTMLImageElement} */ (byId("remote-preview"));
        image.hidden = !preview;
        if (preview) {
            image.src = preview.image;
        }
        this.ipadDevice = device;
        byId("remote-controls").hidden = !device;
        if (!device) {
            return;
        }
        const select = /** @type {HTMLSelectElement} */ (byId("remote-camera"));
        const listed = [...select.options].map((option) => option.value).join();
        if (listed !== device.cameras.map((camera) => camera.deviceId).join()) {
            select.replaceChildren(
                ...device.cameras.map((camera, index) =>
                    Object.assign(document.createElement("option"), {
                        value: camera.deviceId,
                        textContent: camera.label || `iPad camera ${index + 1}`,
                    }),
                ),
            );
        }
        if (device.current) {
            select.value = device.current;
        }
        if (device.watching) {
            watchSelect("remote-watch").value = device.watching;
        }
        byId("remote-camera-start").hidden = device.running;
        byId("remote-camera-stop").hidden = !device.running;
    }

    showRemoteRate(framesPerSecond) {
        const status = byId("remote-status");
        if (!this.ipadConnected) {
            status.textContent = this.lanUrl
                ? `No iPad page open. On the iPad, open ${this.lanUrl}/ipad (pair it once with the code below).`
                : "No iPad page open.";
        } else if (this.ipadDevice?.needsTap) {
            status.textContent = "The iPad needs one tap: press the big button on its screen.";
        } else if (!this.ipadDevice?.running) {
            status.textContent = "iPad connected, camera off. Start it here.";
        } else if (framesPerSecond > 0) {
            status.textContent = `iPad connected: ${Math.round(framesPerSecond)} angle readings a second.`;
        } else {
            status.textContent =
                "iPad connected, but it sees no hand yet. Aim it using the picture below.";
        }
    }

    stop() {
        localStorage.setItem(CAMERA_RUNNING_KEY, "0");
        this.tracker.stop();
        this.recorder.stop();
        byId("camera-start").hidden = false;
        byId("camera-stop").hidden = true;
        this.showStatus("Camera off.", "");
        byId("camera-readout").textContent = "";
    }

    onPosture(captureMs, posture, status) {
        if (posture) {
            this.recorder.addFrame(captureMs, posture);
        }
        const now = performance.now();
        if (now - this.lastStatusMs < STATUS_EVERY_MS) {
            return;
        }
        this.lastStatusMs = now;
        this.showLiveStatus(posture, status);
    }

    showLiveStatus(posture, status) {
        const { text, kind } = trackingStatus(status, "Check the placement steps below.");
        this.showStatus(
            kind === "good" ? `${text} Recording with every key press and ball roll.` : text,
            kind,
        );
        byId("camera-readout").textContent = perHandReadout(
            posture,
            (hand) =>
                `thumb bend ${degrees(hand.thumb.cmc)} / ${degrees(hand.thumb.mcp)} / ${degrees(hand.thumb.ip)}, ` +
                `spread ${degrees(hand.spread)}, wrist sideways ${degrees(hand.wristSideways)}, up ${degrees(hand.wristUp)}.`,
        );
    }

    showStatus(text, kind) {
        byId("camera-status").textContent = text;
        byId("camera-status").className = `hint ${kind}`;
    }

    /**
     * @param {{ label: string, front_samples: number, top_samples: number, thumb_cmc: ?number,
     *   thumb_mcp: ?number, thumb_ip: ?number, thumb_spread: ?number, wrist_up: ?number,
     *   wrist_sideways: ?number, wrist_sideways_from: ?string, tip_height_vs_ball: ?number }[]} groups
     */
    renderResults(groups) {
        const rows = groups.map((group) => [
            group.label,
            `${group.top_samples} / ${group.front_samples}`,
            degrees(group.thumb_cmc),
            degrees(group.thumb_mcp),
            degrees(group.thumb_ip),
            degrees(group.thumb_spread),
            degrees(group.wrist_up),
            group.wrist_sideways_from
                ? `${degrees(group.wrist_sideways)} (${group.wrist_sideways_from})`
                : "–",
            group.tip_height_vs_ball === null ? "–" : group.tip_height_vs_ball.toFixed(2),
        ]);
        fillTable(
            byId("posture-results"),
            `Right hand from the cameras (medians). ${MEASUREMENT_LIMITS}`,
            [
                "Where",
                "Samples (iPhone / iPad)",
                "Thumb base",
                "Thumb middle",
                "Thumb tip",
                "Thumb spread",
                "Wrist up (rough)",
                "Wrist sideways",
                "Thumb tip vs ball",
            ],
            rows,
        );
    }
}
