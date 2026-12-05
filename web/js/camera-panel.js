import { CameraTracker, listCameras } from "./camera.js";
import { PostureRecorder } from "./posture-recorder.js";
import { RemoteView } from "./remote-view.js";
import { fillTable } from "./tables.js";

const STATUS_EVERY_MS = 250;
const REMOTE_FRAME_WAIT_MS = 1500;
const CAMERA_CHOICE_KEY = "keyfit-coach-camera";
const MEASUREMENT_LIMITS =
    "Each camera measures what it sees best: the iPhone's side view the thumb bends, wrist up and thumb height; the iPad's front view the thumb spread (and a rough sideways wrist bend). Without a calibration board each angle is within about 5 to 10 degrees. Heights are in hand lengths (wrist to middle knuckle).";

const byId = (id) => document.getElementById(id);
/** @returns {HTMLSelectElement} */
function cameraChoice() {
    return /** @type {HTMLSelectElement} */ (document.getElementById("camera-choice"));
}
const degrees = (value) => (value === null || value === undefined ? "–" : `${Math.round(value)}°`);

export class CameraPanel {
    constructor({ clock, layout, save, newSessionId }) {
        this.newSessionId = newSessionId;
        this.session = null;
        this.recorder = new PostureRecorder({ clock, layout, save });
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
        });
        this.tracker = new CameraTracker({
            video: byId("camera-video"),
            canvas: byId("camera-overlay"),
            onPosture: (captureMs, posture, status) => this.onPosture(captureMs, posture, status),
        });
        this.lastStatusMs = 0;
        byId("camera-start").addEventListener("click", () => this.start());
        byId("remote-start").addEventListener("click", () => this.startRemote());
        byId("remote-stop").addEventListener("click", () => this.stopRemote());
        byId("remote-copy").addEventListener("click", () =>
            navigator.clipboard.writeText(this.remoteLink),
        );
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
            this.recorder.start(this.sharedSession(), label);
            await this.fillCameraChoices();
            byId("camera-start").hidden = true;
            byId("camera-stop").hidden = false;
        } catch (error) {
            this.tracker.stop();
            this.showStatus(`The camera did not start: ${error.message}`, "warn");
        }
    }

    sharedSession() {
        if (!this.tracker.running && !this.remote.active) {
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

    async startRemote() {
        const session = await this.remote.start();
        this.topRecorder.start(this.sharedSession(), "iPad");
        this.remoteLink = session.url;
        byId("remote-start").hidden = true;
        byId("remote-stop").hidden = false;
        byId("remote-copy").hidden = !session.url;
        byId("remote-status").textContent = session.url
            ? `Open ${session.url} on the iPad (code ${session.code}).`
            : `The iPad can't connect yet: ${session.problem}`;
    }

    async stopRemote() {
        await this.remote.stop();
        this.topRecorder.stop();
        byId("remote-start").hidden = false;
        byId("remote-stop").hidden = true;
        byId("remote-copy").hidden = true;
        byId("remote-status").textContent = "iPad disconnected.";
    }

    showRemoteRate(framesPerSecond) {
        if (!this.remoteLink) {
            return;
        }
        byId("remote-status").textContent =
            framesPerSecond > 0
                ? `iPad connected: ${Math.round(framesPerSecond)} angle readings a second.`
                : `Waiting for the iPad. Open ${this.remoteLink} there and press Start camera.`;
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

    /**
     * @param {{ label: string, side_samples: number, top_samples: number, thumb_cmc: ?number,
     *   thumb_mcp: ?number, thumb_ip: ?number, thumb_spread: ?number, wrist_extension: ?number,
     *   wrist_sideways: ?number, wrist_sideways_from: ?string, tip_height_vs_ball: ?number }[]} groups
     */
    renderResults(groups) {
        const rows = groups.map((group) => [
            group.label,
            `${group.side_samples} / ${group.top_samples}`,
            degrees(group.thumb_cmc),
            degrees(group.thumb_mcp),
            degrees(group.thumb_ip),
            degrees(group.thumb_spread),
            degrees(group.wrist_extension),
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
                "Wrist up",
                "Wrist sideways",
                "Thumb tip vs ball",
            ],
            rows,
        );
    }
}
