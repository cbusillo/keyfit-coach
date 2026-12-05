import { CameraTracker, listCameras } from "./camera.js";
import { PostureRecorder } from "./posture-recorder.js";
import { fillTable } from "./tables.js";

const STATUS_EVERY_MS = 250;
const CAMERA_CHOICE_KEY = "keyfit-coach-camera";
const MEASUREMENT_LIMITS =
    "One side camera: joint angles are within about 5 to 10 degrees; sideways wrist bend is rough from the side. Heights are in hand lengths (wrist to middle knuckle).";

const byId = (id) => document.getElementById(id);
const cameraChoice = () => /** @type {HTMLSelectElement} */ (byId("camera-choice"));
const degrees = (value) => (value === null || value === undefined ? "–" : `${Math.round(value)}°`);

export class CameraPanel {
    constructor({ clock, layout, save, newSessionId }) {
        this.newSessionId = newSessionId;
        this.recorder = new PostureRecorder({ clock, layout, save });
        this.tracker = new CameraTracker({
            video: byId("camera-video"),
            canvas: byId("camera-overlay"),
            onPosture: (captureMs, posture, status) => this.onPosture(captureMs, posture, status),
        });
        this.lastStatusMs = 0;
        byId("camera-start").addEventListener("click", () => this.start());
        byId("camera-stop").addEventListener("click", () => this.stop());
        byId("camera-choice").addEventListener("change", (event) => {
            if (event.target instanceof HTMLSelectElement) {
                localStorage.setItem(CAMERA_CHOICE_KEY, event.target.value);
            }
        });
    }

    async fillCameraChoices() {
        const cameras = await listCameras();
        const saved = localStorage.getItem(CAMERA_CHOICE_KEY);
        const iphone = cameras.find((camera) => /iphone/i.test(camera.label));
        const choice = cameraChoice();
        choice.replaceChildren(
            ...cameras.map((camera, index) =>
                Object.assign(document.createElement("option"), {
                    value: camera.deviceId,
                    textContent: camera.label || `Camera ${index + 1}`,
                }),
            ),
        );
        choice.value = saved ?? iphone?.deviceId ?? cameras[0]?.deviceId ?? "";
    }

    async start() {
        this.showStatus("Starting the camera and loading the hand tracker…", "");
        try {
            const label = await this.tracker.start(cameraChoice().value);
            this.recorder.start(this.newSessionId(), label);
            await this.fillCameraChoices();
            byId("camera-start").hidden = true;
            byId("camera-stop").hidden = false;
        } catch (error) {
            this.tracker.stop();
            this.showStatus(`The camera did not start: ${error.message}`, "warn");
        }
    }

    stop() {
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
        if (!status.handFound) {
            this.showStatus("No hand found. Check the placement steps below.", "warn");
        } else if (!status.elbowFound) {
            this.showStatus(
                "Hand found, elbow out of view: thumb angles only. Move the phone back.",
                "warn",
            );
        } else {
            this.showStatus(
                "Hand and elbow found. Recording with every key press and ball roll.",
                "good",
            );
        }
        byId("camera-readout").textContent = posture
            ? `Thumb bend: base ${degrees(posture.thumb.cmc)}, middle ${degrees(posture.thumb.mcp)}, tip ${degrees(posture.thumb.ip)}. ` +
              `Wrist: up ${degrees(posture.wrist?.extension)}, sideways ${degrees(posture.wrist?.deviation)}.`
            : "";
    }

    showStatus(text, kind) {
        byId("camera-status").textContent = text;
        byId("camera-status").className = `hint ${kind}`;
    }

    renderResults(groups) {
        const rows = groups.map((group) => [
            group.label,
            group.samples,
            degrees(group.thumb_cmc),
            degrees(group.thumb_mcp),
            degrees(group.thumb_ip),
            degrees(group.wrist_extension),
            degrees(group.wrist_deviation),
            group.tip_height_vs_ball === null ? "–" : group.tip_height_vs_ball.toFixed(2),
        ]);
        fillTable(
            byId("posture-results"),
            `Right hand from the camera (medians). ${MEASUREMENT_LIMITS}`,
            [
                "Where",
                "Samples",
                "Thumb base",
                "Thumb middle",
                "Thumb tip",
                "Wrist up",
                "Wrist sideways",
                "Thumb tip vs ball",
            ],
            rows,
        );
    }
}
