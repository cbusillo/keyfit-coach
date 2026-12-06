import { PostureRecorder } from "./posture-recorder.js";
import { RemoteView } from "./remote-view.js";
import { fillTable } from "./tables.js";

const REMOTE_FRAME_WAIT_MS = 1500;
const VIEWS = { top: "Looking down from above", front: "In front of the hands" };
const WATCHING = {
    right: "Watches the right hand",
    left: "Watches the left hand",
    both: "Watches both (needs shoulders in view)",
};
const MEASUREMENT_LIMITS =
    "Each angle comes from the camera that sees it best: from above, the thumb's spread and the wrist's sideways bend; from the front, the thumb tip's height compared with the ball. Thumb bends come from both. Wrist bending up is rough from either view. Without a calibration board each angle is within about 5 to 10 degrees. Heights are in hand lengths (wrist to middle knuckle).";

const byId = (id) => document.getElementById(id);
const degrees = (value) => (value === null || value === undefined ? "–" : `${Math.round(value)}°`);

const LENSES = [
    { pattern: /ultra wide/i, name: "Ultra Wide 0.5×", widest: 0.5 },
    { pattern: /triple/i, name: "Triple (0.5× and up)", widest: 0.5 },
    { pattern: /dual wide/i, name: "Dual Wide (0.5× and up)", widest: 0.5 },
    { pattern: /dual/i, name: "Dual (1× and up)", widest: 1 },
    { pattern: /tele/i, name: "Telephoto", widest: null },
    { pattern: /front/i, name: "Front", widest: null },
    { pattern: /^back camera$/i, name: "Wide 1×", widest: 1 },
];

const lensFor = (label) => LENSES.find((lens) => lens.pattern.test(label ?? "")) ?? null;

export function lensName(label) {
    return lensFor(label)?.name ?? label;
}

export function zoomText(zoom, label) {
    if (typeof zoom !== "number") {
        return "–";
    }
    const widest = lensFor(label)?.widest;
    const onThePhone = widest ? ` (${(zoom * widest).toFixed(1)}× on the phone)` : "";
    return `${zoom.toFixed(1)}${onThePhone}`;
}

const BLACK_LUMA = 8;
const LAG_WARNING_MS = 300;
const PROBLEM_TEXT = {
    muted: "iOS has paused this camera: another app (such as LensLink) may be using it, or the page is in the background.",
    paused: "The video stopped; trying to restart it.",
    noFrames: "The camera is open but no frames arrive.",
    black: "The camera is sending black.",
};

function element(tag, properties = {}) {
    return Object.assign(document.createElement(tag), properties);
}

function options(select, choices) {
    const wanted = choices.map(([value]) => value).join();
    if ([...select.options].map((option) => option.value).join() === wanted) {
        return;
    }
    select.replaceChildren(
        ...choices.map(([value, textContent]) => element("option", { value, textContent })),
    );
}

class DeviceCard {
    constructor(deviceId, remote) {
        const control = (wish) => void remote.control(deviceId, wish);
        this.root = element("article", { className: "camera-card" });
        this.name = element("input", { className: "camera-name", ariaLabel: "Device name" });
        this.start = element("button", { textContent: "Start" });
        this.stop = element("button", { textContent: "Stop", className: "secondary" });
        this.status = element("p", { className: "hint" });
        this.preview = element("img", { alt: "What it sees" });
        this.aiming = element("p", { className: "hint" });
        this.lag = element("p", { className: "hint" });
        this.camera = element("select", { ariaLabel: "Lens" });
        this.zoom = element("input", { type: "range", ariaLabel: "Zoom" });
        this.view = element("select", { ariaLabel: "Which view this camera is" });
        this.watching = element("select", { ariaLabel: "Which hand it watches" });
        this.lensLabel = null;
        this.cameraOpen = false;
        options(this.view, Object.entries(VIEWS));
        options(this.watching, Object.entries(WATCHING));
        this.name.addEventListener("change", () => control({ name: this.name.value.trim() }));
        this.start.addEventListener("click", () => control({ running: true }));
        this.stop.addEventListener("click", () => control({ running: false }));
        this.camera.addEventListener("change", () =>
            control({ camera: this.camera.value, running: true }),
        );
        this.zoom.addEventListener("input", () => this.showAiming(Number(this.zoom.value)));
        this.zoom.addEventListener("change", () => control({ zoom: Number(this.zoom.value) }));
        this.view.addEventListener("change", () => control({ view: this.view.value }));
        this.watching.addEventListener("change", () => control({ watching: this.watching.value }));
        const head = element("div", { className: "camera-card-head" });
        head.append(this.name, this.start, this.stop);
        const frame = element("div", { className: "camera-frame" });
        frame.append(this.preview);
        this.zooming = element("label", { className: "camera-zoom" });
        this.zooming.append("Zoom", this.zoom);
        const lens = element("div", { className: "controls" });
        lens.append(this.camera, this.zooming);
        const role = element("div", { className: "controls" });
        role.append(this.view, this.watching);
        this.root.append(head, this.status, this.lag, frame, this.aiming, lens, role);
    }

    show(device, framesPerSecond) {
        const state = device.state ?? { running: false, cameras: [], needsTap: false };
        if (document.activeElement !== this.name) {
            this.name.value = device.name;
        }
        this.view.value = device.wanted.view;
        this.watching.value = state.watching ?? device.wanted.watching ?? "right";
        options(
            this.camera,
            state.cameras.map((camera, index) => [
                camera.deviceId,
                lensName(camera.label) || `Camera ${index + 1}`,
            ]),
        );
        if (state.current) {
            this.camera.value = state.current;
        }
        this.start.hidden = state.cameraOpen;
        this.stop.hidden = !state.cameraOpen;
        this.preview.hidden = !device.preview || !state.cameraOpen;
        if (device.preview) {
            const { image } = device.preview;
            this.preview.src = image;
        }
        this.status.textContent = deviceStatus(device.name, state, framesPerSecond);
        this.showLag(device, state);
        this.showZoom(state);
    }

    showLag(device, state) {
        const timing = device.timing;
        this.lag.hidden = !state.cameraOpen || device.lagMs == null;
        if (this.lag.hidden) {
            return;
        }
        const behind = device.lagMs > LAG_WARNING_MS;
        this.lag.className = behind ? "hint lag-warning" : "hint";
        this.lag.textContent =
            `${behind ? "Running behind: " : ""}${(device.lagMs / 1000).toFixed(1)} s from camera to Mac ` +
            `(tracking ${timing.inferenceMs ?? "–"} ms a frame, last upload ${timing.lastUploadMs ?? "–"} ms).`;
    }

    showZoom(state) {
        this.lensLabel = state.cameras.find((camera) => camera.deviceId === state.current)?.label;
        this.cameraOpen = state.cameraOpen;
        this.zooming.hidden = !state.cameraOpen || !state.zoom;
        if (document.activeElement === this.zoom) {
            return;
        }
        this.showAiming(state.zoom?.value);
        if (!state.zoom) {
            return;
        }
        Object.assign(this.zoom, {
            min: String(state.zoom.min),
            max: String(state.zoom.max),
            step: String(state.zoom.step ?? 0.1),
            value: String(state.zoom.value ?? state.zoom.min),
        });
    }

    showAiming(zoom) {
        const lens = this.lensLabel ? lensName(this.lensLabel) : "Camera";
        this.aiming.textContent = this.cameraOpen
            ? `${lens}, zoom ${zoomText(zoom, this.lensLabel)}`
            : "Camera off.";
    }
}

function deviceStatus(name, state, framesPerSecond) {
    if (state.needsTap) {
        return `The ${name} needs one tap: press the big button on its screen.`;
    }
    if (!state.cameraOpen) {
        return "Camera off. Start it here.";
    }
    const health = state.health;
    if (!health) {
        return "Starting the camera…";
    }
    if (health.problem) {
        return black(health) ?? PROBLEM_TEXT[health.problem];
    }
    const camera = `${Math.round(health.framesPerSecond)} frames a second`;
    const trackerError = health.error ? ` Hand tracker error: ${health.error}` : "";
    if (framesPerSecond > 0) {
        return `${camera}, ${Math.round(framesPerSecond)} angle readings a second.${trackerError}`;
    }
    return `${camera}, but it sees no hand yet. Aim it using the picture.${trackerError}`;
}

function black(health) {
    if (health.problem !== "black") {
        return null;
    }
    if ((health.firstLuma ?? 0) >= BLACK_LUMA) {
        const tracking =
            health.delegate === "CPU"
                ? "Hand tracking already runs on the CPU."
                : "Hand tracking is switching to the CPU.";
        return `${PROBLEM_TEXT.black} It was bright at first. ${tracking}`;
    }
    return "Camera blocked: it sends only black, probably because of remote view (Device Hub) or iPhone Mirroring. End it; the picture comes back by itself.";
}

export class CameraPanel {
    constructor({ clock, layout, save, newSessionId }) {
        this.newSessionId = newSessionId;
        this.session = null;
        this.publicUrl = null;
        this.cards = new Map();
        this.recorders = Object.fromEntries(
            Object.keys(VIEWS).map((view) => [
                view,
                new PostureRecorder({
                    clock,
                    layout,
                    save,
                    view,
                    frameWaitMs: REMOTE_FRAME_WAIT_MS,
                }),
            ]),
        );
        this.remote = new RemoteView({
            onFrame: (pageMs, frame) =>
                frame.posture &&
                this.recorders[frame.view]?.addFrame(pageMs, frame.posture, frame.setup),
            onDevices: ({ devices, publicUrl }) => {
                this.publicUrl = publicUrl;
                this.showDevices(devices);
            },
        });
        void this.remote.follow();
    }

    showDevices(devices) {
        this.followRecorders(devices);
        for (const [deviceId, card] of this.cards) {
            if (!devices.some((device) => device.deviceId === deviceId)) {
                card.root.remove();
                this.cards.delete(deviceId);
            }
        }
        for (const device of devices) {
            if (!this.cards.has(device.deviceId)) {
                const card = new DeviceCard(device.deviceId, this.remote);
                this.cards.set(device.deviceId, card);
                byId("camera-devices").append(card.root);
            }
            this.cards
                .get(device.deviceId)
                .show(device, this.remote.framesPerSecond(device.deviceId));
        }
        const open = this.publicUrl
            ? `open ${this.publicUrl}/camera on it`
            : "open the camera page on it";
        byId("camera-status").textContent = devices.length
            ? `To add another camera, ${open}.`
            : `No camera connected. On the iPhone or iPad, ${open} and sign in.`;
    }

    followRecorders(devices) {
        for (const [view, recorder] of Object.entries(this.recorders)) {
            const running = devices.filter(
                (device) => device.wanted.view === view && device.state?.running,
            );
            if (running.length && !recorder.session) {
                recorder.start(
                    this.sharedSession(),
                    running.map((device) => device.name).join(" + "),
                );
            } else if (!running.length && recorder.session) {
                recorder.stop();
            }
        }
    }

    sharedSession() {
        if (!Object.values(this.recorders).some((recorder) => recorder.session)) {
            this.session = null;
        }
        this.session ??= this.newSessionId();
        return this.session;
    }

    onKey(event) {
        for (const recorder of Object.values(this.recorders)) {
            recorder.onKey(event);
        }
    }

    onMove(event) {
        for (const recorder of Object.values(this.recorders)) {
            recorder.onMove(event);
        }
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
                "Samples (above / front)",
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
