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

const LENS_NAMES = [
    [/ultra wide/i, "Ultra Wide 0.5×"],
    [/tele/i, "Telephoto"],
    [/front/i, "Front"],
    [/^back camera$/i, "Wide 1×"],
];

export function lensName(label) {
    return LENS_NAMES.find(([pattern]) => pattern.test(label))?.[1] ?? label;
}

const zoomText = (zoom) => (typeof zoom === "number" ? `${zoom.toFixed(1)}×` : "–");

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
        this.root = element("div", { className: "remote-box" });
        this.title = element("p", { className: "prompt" });
        this.status = element("p", { className: "hint" });
        this.view = element("select", { ariaLabel: "Which view this camera is" });
        this.watching = element("select", { ariaLabel: "Which hand it watches" });
        this.camera = element("select", { ariaLabel: "Which camera on the device" });
        this.start = element("button", { textContent: "Start camera" });
        this.stop = element("button", { textContent: "Stop camera", className: "secondary" });
        this.preview = element("img", { className: "remote-preview", alt: "What it sees" });
        this.zoom = element("input", { type: "range", ariaLabel: "Zoom" });
        this.zoomLabel = element("span", { className: "hint" });
        this.aiming = element("p", { className: "hint" });
        this.zooming = element("div", { className: "controls" });
        options(this.view, Object.entries(VIEWS));
        options(this.watching, Object.entries(WATCHING));
        const control = (wish) => void remote.control(deviceId, wish);
        this.view.addEventListener("change", () => control({ view: this.view.value }));
        this.watching.addEventListener("change", () => control({ watching: this.watching.value }));
        this.camera.addEventListener("change", () =>
            control({ camera: this.camera.value, running: true }),
        );
        this.start.addEventListener("click", () => control({ running: true }));
        this.stop.addEventListener("click", () => control({ running: false }));
        this.zoom.addEventListener("input", () => {
            this.zoomLabel.textContent = `Zoom ${zoomText(Number(this.zoom.value))}`;
        });
        this.zoom.addEventListener("change", () => control({ zoom: Number(this.zoom.value) }));
        const controls = element("div", { className: "controls" });
        controls.append(this.view, this.watching, this.camera, this.start, this.stop);
        this.zooming.append(this.zoom, this.zoomLabel);
        this.root.append(
            this.title,
            controls,
            this.status,
            this.preview,
            this.aiming,
            this.zooming,
        );
    }

    show(device, framesPerSecond) {
        const state = device.state ?? { running: false, cameras: [], needsTap: false };
        this.title.textContent = device.name;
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
        this.start.hidden = state.running;
        this.stop.hidden = !state.running;
        this.preview.hidden = !device.preview;
        if (device.preview) {
            this.preview.src = device.preview.image;
        }
        this.status.textContent = deviceStatus(device.name, state, framesPerSecond);
        this.showZoom(state);
    }

    showZoom(state) {
        const lens = state.cameras.find((camera) => camera.deviceId === state.current)?.label;
        this.aiming.hidden = !state.running;
        this.aiming.textContent = `${lens ? lensName(lens) : "Camera"}, zoom ${zoomText(state.zoom?.value)}`;
        this.zooming.hidden = !state.running || !state.zoom;
        if (!state.zoom || document.activeElement === this.zoom) {
            return;
        }
        Object.assign(this.zoom, {
            min: String(state.zoom.min),
            max: String(state.zoom.max),
            step: String(state.zoom.step ?? 0.1),
            value: String(state.zoom.value ?? state.zoom.min),
        });
        this.zoomLabel.textContent = `Zoom ${zoomText(state.zoom.value)}`;
    }
}

function deviceStatus(name, state, framesPerSecond) {
    if (state.needsTap) {
        return `The ${name} needs one tap: press the big button on its screen.`;
    }
    if (!state.running) {
        return "Camera off. Start it here.";
    }
    if (framesPerSecond > 0) {
        return `${Math.round(framesPerSecond)} angle readings a second.`;
    }
    return "Running, but it sees no hand yet. Aim it using the picture.";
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
