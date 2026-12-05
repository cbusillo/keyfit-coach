import { CameraTracker, listCameras } from "./camera.js";
import { topViewFrom } from "./posture.js";
import { ServerClock } from "./server-clock.js";

const SEND_EVERY_MS = 100;
const RESYNC_EVERY_MS = 10000;
const STATUS_EVERY_MS = 250;
const VIEW = "front";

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
        byId("camera-start").addEventListener("click", () => this.start());
        byId("camera-stop").addEventListener("click", () => this.stop());
    }

    async fillCameraChoices() {
        const cameras = await listCameras();
        const front = cameras.find((camera) => /front/i.test(camera.label));
        cameraChoice().replaceChildren(
            ...cameras.map((camera, index) =>
                Object.assign(document.createElement("option"), {
                    value: camera.deviceId,
                    textContent: camera.label || `Camera ${index + 1}`,
                }),
            ),
        );
        cameraChoice().value = front?.deviceId ?? cameras[0]?.deviceId ?? "";
    }

    async start() {
        this.showStatus("Starting the camera and loading the hand tracker…", "");
        try {
            const roundTripMs = await this.clock.sync();
            await this.tracker.start(cameraChoice().value);
            await this.fillCameraChoices();
            byId("remote-link").textContent =
                `Connected to the Mac (clock within ${Math.ceil(roundTripMs / 2)} ms)`;
            this.timers = [
                setInterval(() => this.send(), SEND_EVERY_MS),
                setInterval(() => this.clock.sync(), RESYNC_EVERY_MS),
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
        if (!status.handFound) {
            this.showStatus("No hand found. Check the placement steps.", "warn");
        } else if (!status.elbowFound) {
            this.showStatus("Hand found, elbow out of view: thumb spread only.", "warn");
        } else {
            this.showStatus("Hand and elbow found. Sending angles to the Mac.", "good");
        }
        byId("camera-readout").textContent = posture
            ? `Thumb spread ${degrees(posture.thumbSpread)}. Wrist sideways ${degrees(posture.wristSideways)}.`
            : "";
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
